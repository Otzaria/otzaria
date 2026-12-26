import 'package:otzaria/widgets/misc/escape_layers.dart';
import 'package:otzaria/navigation/view/title_bar_flyout.dart';
import 'package:otzaria/navigation/title_bar_flyout_controller.dart';
import 'package:otzaria/library/view/library_panel.dart';
import 'package:otzaria/widgets/dialogs/dialog_panel_scope.dart';
import 'package:otzaria/indexing/models/indexing_resource_policy.dart';
import 'package:otzaria/theme/layout_tokens.dart';
import 'package:otzaria/data/book_identity.dart';
// לתחזוקת חיבור הסיור המודרך למסך הראשי ראו:
// docs/guided_tour_developer_guide.md

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:otzaria_icons/otzaria_icons.dart';
import 'package:otzaria/app_report/view/app_report_dialog.dart';
import 'package:otzaria/app_scope/process_duties.dart';
import 'package:otzaria/core/windowing/app_window_keys.dart';
import 'package:otzaria/core/windowing/app_window_scope.dart';
import 'package:otzaria/core/startup_timeline.dart';
import 'package:otzaria/core/window_persistence.dart';
import 'package:otzaria/core/windowing/runner_window_channel.dart';
import 'package:otzaria/core/windowing/window_opener.dart';
import 'package:otzaria/widgets/misc/rtl_icon.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/core/error_log_file.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/core/messages/common_messages.dart';
import 'package:otzaria/core/messages/library_messages.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/core/focus_repository.dart';
import 'package:otzaria/data/data_providers/db_read_worker.dart';
import 'package:otzaria/data/data_providers/tantivy_data_provider.dart';
import 'package:otzaria/indexing/bloc/indexing_bloc.dart';
import 'package:otzaria/indexing/bloc/indexing_event.dart';
import 'package:otzaria/indexing/bloc/indexing_state.dart';
import 'package:otzaria/attached_libraries/external_link_work_status.dart';
import 'package:otzaria/attached_libraries/repository/external_link_repository.dart';
import 'package:otzaria/indexing/indexing_work_status.dart';
import 'package:otzaria/indexing/indexing_resource_mode_listener.dart';
import 'package:otzaria/indexing/models/index_update_mode.dart';
import 'package:otzaria/indexing/repository/indexing_repository.dart';
import 'package:otzaria/core/windowing/window_title_sync.dart';
import 'package:otzaria/core/windowing/window_fullscreen_cubit.dart';
import 'package:otzaria/core/windowing/window_role.dart';
import 'package:otzaria/navigation/utils/refresh_indexing_plan.dart';
import 'package:otzaria/navigation/bloc/navigation_bloc.dart';
import 'package:otzaria/navigation/bloc/navigation_event.dart';
import 'package:otzaria/navigation/bloc/navigation_state.dart';
import 'package:otzaria/navigation/startup_indexing_decision.dart';
import 'package:otzaria/navigation/view/startup_work_gate.dart';
import 'package:otzaria/settings/dialogs/reports_management_dialog.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/find_ref/bloc/find_ref_bloc.dart';
import 'package:otzaria/find_ref/view/find_ref_dialog.dart';
import 'package:otzaria/find_ref/bloc/find_ref_event.dart';
import 'package:otzaria/find_ref/bloc/find_ref_state.dart';
import 'package:otzaria/library/models/library.dart' as library_model;
import 'package:otzaria/library/hidden/hidden_library_store.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/search/view/search_dialog.dart';
import 'package:otzaria/semantic_search/models/semantic_result_item.dart';
import 'package:otzaria/semantic_search/repository/semantic_search_repository.dart';
import 'package:otzaria/semantic_search/semantic_work_status.dart';
import 'package:otzaria/library/view/library_browser.dart';
import 'package:otzaria/tabs/reading_screen.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/bloc/text_book_event.dart';
import 'package:otzaria/personal_notes/services/personal_notes_user_book_keys.dart';
import 'package:otzaria/tabs/models/tool_tab.dart';
import 'package:otzaria/tools/open_tool_tab.dart';
import 'package:otzaria/tools/tool_catalog_entry.dart';
import 'package:otzaria/tools/tools_launcher_controller.dart';
import 'package:otzaria/tools/view/tools_launcher_panel.dart';
import 'package:otzaria/shortcuts/keyboard_shortcuts.dart';
import 'package:otzaria/shortcuts/shortcut_helper.dart';
import 'package:otzaria/shortcuts/shortcut_validator.dart';

import 'dart:async';
import 'dart:convert';

import 'package:otzaria/update/my_update_widget.dart';
import 'package:otzaria/tools/calendar/bloc/calendar_cubit.dart';
import 'package:otzaria/widgets/dialogs/ad_popup_dialog.dart';
import 'package:otzaria/settings/services/safer_mode_guard.dart';
import 'package:otzaria/main.dart'
    show appWindowListener, presentMainWindow, startupRecoveryVerified;
import 'package:otzaria/core/splash_screen.dart' show SplashIcon;
import 'package:otzaria/navigation/view/bottom_nav_labels.dart';
import 'package:otzaria/navigation/view/custom_title_bar.dart';
import 'package:otzaria/navigation/view/reading_tabs_side_panel.dart';
import 'package:otzaria/migration/sync/background_sync_initializer.dart';
import 'package:otzaria/library/bloc/library_bloc.dart';
import 'package:otzaria/library/bloc/library_event.dart';
import 'package:otzaria/library/bloc/library_state.dart';
import 'package:otzaria/workspaces/bloc/workspace_bloc.dart';
import 'package:otzaria/workspaces/bloc/workspace_state.dart';
import 'package:otzaria/widgets/layout/context_overlay_panel.dart';
import 'package:otzaria/work_status/work_status_cubit.dart';
import 'package:otzaria/work_status/work_status_overlay.dart';
import 'package:otzaria/core/windowing/device_chrome.dart';
import 'package:otzaria/history/bloc/history_bloc.dart';
import 'package:otzaria/history/bloc/history_event.dart';
import 'package:otzaria/history/view/history_screen.dart';
import 'package:otzaria/bookmarks/view/bookmark_screen.dart';
import 'package:otzaria/core/update_check_frequency.dart';
import 'package:otzaria/settings/settings_exports.dart';
import 'package:otzaria/library_update/bloc/library_update_bloc.dart';
import 'package:otzaria/library_update/library_update_work_status.dart';
import 'package:otzaria/library_update/changes_notes/library_changes_notes.dart';
import 'package:otzaria/library_update/mirror/library_mirror_update_coordinator.dart';
import 'package:otzaria/library_update/mirror/library_mirror_update_results_log.dart';
import 'package:otzaria/plugins/services/plugin_fixed_page_events.dart';
import 'package:otzaria/plugins/services/plugin_install_results_log.dart';
import 'package:otzaria/plugins/services/plugin_install_report_service.dart';
import 'package:otzaria/theme/app_motion.dart';
import 'package:otzaria/theme/app_surfaces.dart';
import 'package:otzaria/theme/app_density.dart';
import 'package:otzaria/utils/ui/fullscreen_helper.dart';
import 'package:otzaria/widgets/dialogs/app_dialogs.dart';
import 'package:otzaria/widgets/navigation/nav_rail_column.dart';
import 'package:otzaria/widgets/navigation/nav_rail_item.dart';
import 'package:otzaria/plugins/services/plugin_page_launcher.dart';
import 'package:otzaria/plugins/services/plugin_runtime_dispatcher.dart';
import 'package:otzaria/plugins/models/plugin_book_identity.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_event.dart';
import 'package:otzaria/tabs/bloc/tabs_state.dart';
import 'package:otzaria/tabs/models/combined_tab.dart';
import 'package:otzaria/tabs/models/searching_tab.dart';
import 'package:otzaria/tabs/models/semantic_search_tab.dart';
import 'package:otzaria/tabs/models/tab.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/tabs/models/pdf_tab.dart';
import 'package:otzaria/tabs/services/windows_jump_list_service.dart';
import 'package:otzaria/plugins/bloc/plugin_system_bloc.dart';
import 'package:otzaria/plugins/bloc/plugin_system_event.dart';
import 'package:otzaria/plugins/bloc/plugin_system_state.dart';
import 'package:otzaria/plugins/models/installed_plugin.dart';
import 'package:otzaria/plugins/models/plugin_install_decision.dart';
import 'package:otzaria/plugins/utils/plugin_icon_resolver.dart';
import 'package:otzaria/plugins/utils/platform_brightness_listener.dart';
import 'package:otzaria/plugins/utils/plugin_fullscreen_event_forwarder.dart';
import 'package:otzaria/plugins/utils/plugin_theme_changed_payload.dart';
import 'package:otzaria/core/sequential_dialog_queue.dart';
import 'package:otzaria/app_scope/external_activation_service.dart';
import 'package:otzaria/core/external_uri_router.dart';
import 'package:otzaria/find_ref/find_ref_deep_link.dart';
import 'package:otzaria/core/info/app_info_service.dart';
import 'package:otzaria/core/info/view/app_info_dialog.dart';
import 'package:otzaria/plugins/repository/plugin_registry_repository.dart';
import 'package:otzaria/tools/built_in_tools_catalog.dart';
import 'package:otzaria/plugins/services/reader_location_tracker.dart';
import 'package:otzaria/tour/bloc/tour_cubit.dart';
import 'package:otzaria/tour/models/live_tip.dart';
import 'package:otzaria/tour/models/tour_step.dart';
import 'package:otzaria/tour/view/tour_overlay_screen.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/plugins/view/plugin_background_host.dart';
import 'package:otzaria/plugins/view/plugin_install_screen.dart';
import 'package:otzaria/utils/navigation/external_action_dispatcher.dart';
import 'package:otzaria/utils/navigation/external_book_link_resolver.dart';
import 'package:otzaria/utils/navigation/open_book.dart';
import 'package:otzaria/utils/file/open_in_file_manager.dart';
import 'package:kosher_dart/kosher_dart.dart' show Daf;
import 'package:otzaria/theme/app_tokens.dart';
import 'package:otzaria/widgets/layout/chrome_auto_hide.dart';
import 'package:otzaria/tools/calendar/helpers/calendar_date_helpers.dart'
    show getDafYomi, formatAmud;
import 'package:otzaria/tools/calendar/helpers/daf_yomi_navigation.dart'
    show openDafYomiBook;
import 'package:otzaria/widgets/dialogs/dialog_teardown.dart';
import 'package:otzaria/widgets/selection/offscreen_selection_toolbar.dart';

/// פריט מאוחד לסרגל הניווט הראשי — מייצג תוסף או כלי-מובנה שהוצמד לסרגל.
///
/// סרגל הניווט מטפל בשניהם באופן זהה (אותו אזור, אותה מסלול ניווט אל מסך
/// הכלים). ייצוג מאוחד חוסך כפילות בלוגיקת ה-`_buildBarDestinations` /
/// `_getBarSelectedIndex` / `_onBarNavTap`.
class _PinnedToolNavItem {
  final String toolId;
  final String label;

  /// אייקון Fluent. `null` רק אם הפריט משתמש ב-[imageAsset] במקום.
  final IconData? icon;

  /// נכס תמונה (PNG/SVG דרך AssetImage). מועדף אם קיים — תואם לכלים
  /// מובנים כמו "שמור וזכור" שמשתמשים בלוגו ייחודי במקום באייקון Fluent.
  final String? imageAsset;

  const _PinnedToolNavItem({
    required this.toolId,
    required this.label,
    this.icon,
    this.imageAsset,
  }) : assert(
         icon != null || imageAsset != null,
         'pinned nav item must have an icon or image asset',
       );

  factory _PinnedToolNavItem.fromBuiltIn(BuiltInToolMeta meta) {
    return _PinnedToolNavItem(
      toolId: meta.toolId,
      label: meta.label,
      icon: meta.icon,
      imageAsset: meta.imageIcon,
    );
  }

  factory _PinnedToolNavItem.fromPlugin(InstalledPlugin plugin) {
    return _PinnedToolNavItem(
      toolId: plugin.pluginId,
      label: plugin.manifest.toolTabTitle,
      icon:
          pluginIconFromName(plugin.manifest.toolTabIconName) ??
          FluentIcons.puzzle_piece_24_regular,
    );
  }

  /// ה-widget של האייקון לשימוש ב-Bar וב-NavRail.
  Widget buildIcon() {
    if (imageAsset != null) {
      return ImageIcon(AssetImage(imageAsset!), size: 24);
    }
    return RtlIcon(icon!);
  }
}

/// ההחלטות שבקשת התקנה או עדכון של תוסף משאירה למשתמש.
///
/// עדכון שאין בו מה להחליט אינו נפתח לדיאלוג (issue #1410).
PluginInstallDecision resolvePluginInstallPrompt(
  PluginSystemInstallRequiresPermissions state, {
  required bool isOfflineMode,
}) => resolvePluginInstallDecision(
  manifest: state.manifest,
  previousVersion: state.previousVersion,
  previousGrantedPermissions: state.previousGrantedPermissions,
  isOfflineMode: isOfflineMode,
  isUserInitiated: state.isUserInitiated,
);

class MainWindowScreen extends StatefulWidget {
  const MainWindowScreen({super.key});

  @override
  MainWindowScreenState createState() => MainWindowScreenState();
}

enum LibraryPageBuildDecision {
  buildRealPage,
  usePlaceholder,
  keepExistingPage,
}

@visibleForTesting
LibraryPageBuildDecision resolveLibraryPageBuildDecision({
  required bool hasBuiltRealPage,
  required Screen currentScreen,
}) {
  // LibraryBrowser הוא תמיד עמוד הספרייה (גם כשאין ספרייה — הוא מציג את מסך
  // ההגדרה בתוך אזור התוכן), ולכן אין צורך לבנותו מחדש על שינוי מצב. בונים אותו
  // פעם אחת כשהמשתמש מבקש את הספרייה; עד אז placeholder זול.
  if (hasBuiltRealPage) {
    return LibraryPageBuildDecision.keepExistingPage;
  }
  return currentScreen == Screen.library
      ? LibraryPageBuildDecision.buildRealPage
      : LibraryPageBuildDecision.usePlaceholder;
}

@visibleForTesting
bool shouldDispatchHebrewBooksPathChange(LibraryState current) =>
    current.changedHebrewBooksPath != null;

@visibleForTesting
Map<String, dynamic> hebrewBooksPathSettingsChangedPayload(String path) => {
  'key': SettingsRepository.keyHebrewBooksPath,
  'newValue': path,
};

/// האם קישור חיצוני מעלה את החלון לפני הטיפול. "חלון חדש" לא ביקש חלון קיים,
/// אלא בחלון יחיד: שם הוא לא ייפתח, ולכן מציגים את הראשי (גם מוסתר).
@visibleForTesting
bool externalActionRaisesWindow(
  ExternalUriAction action, {
  required bool canOpenWindows,
}) => action is! OpenNewWindowAction || !canOpenWindows;

/// הכרטיסיה שקישור `open/tab` מבקש, לפי זהות או לפי מיקום בקישור הישן.
@visibleForTesting
int? resolveSwitchToTabIndex(
  List<OpenedTab> tabs, {
  required int? index,
  String? key,
}) {
  if (key == null) {
    return index != null && index >= 0 && index < tabs.length ? index : null;
  }
  final found = tabs.indexWhere((tab) => tab.runtimeId == key);
  return found < 0 ? null : found;
}

/// האם למקד אוטומטית את שדה החיפוש בכניסה למסך הספרייה — במובייל המקלדת
/// הייתה נפתחת בכל כניסה, כולל בחזרה מההגדרות, ומכסה חצי מסך.
@visibleForTesting
bool shouldAutofocusLibrarySearch(TargetPlatform platform) =>
    platform != TargetPlatform.android && platform != TargetPlatform.iOS;

/// אופן המעבר מהעמוד שה-PageController מציג כרגע אל עמוד היעד.
enum PageTransitionKind { snap, slide, crossSlide }

@visibleForTesting
PageTransitionKind resolvePageTransition({
  required int currentPage,
  required int targetPage,
}) {
  final distance = (currentPage - targetPage).abs();
  // מרחק 0 — ה-controller כבר על היעד ורק המצב הלוגי פיגר (למשל אנימציה שנתקעה
  // בעוד החלון מוסתר). החלקה חוצה כאן מחשבת עמוד-שכן שלילי וקורסת ב-build.
  if (distance == 0) return PageTransitionKind.snap;
  return distance == 1
      ? PageTransitionKind.slide
      : PageTransitionKind.crossSlide;
}

/// האם העמוד הראשי אינו על היעד. [shownPage] הוא מה שה-PageView מציג בפועל:
/// PageView שנבנה מחדש חוזר ל-initialPage בעוד [cachedPage] נשאר, והפער
/// הזה הציג ספרייה בתוך טאב קריאה בלי להתרפא לעולם.
@visibleForTesting
bool shouldResyncMainPage({
  required int targetPage,
  required int cachedPage,
  required double? shownPage,
}) =>
    cachedPage != targetPage ||
    (shownPage?.round() ?? targetPage) != targetPage;

/// החלוניות שנפתחות ליד העיון, כמו "כלים", במקום מסך או דיאלוג.
enum _SidePanel { library, find, search }

/// רוחב חלוניות הספרייה, האיתור והחיפוש.
const double _kSidePanelWidth = 440;

final _mainWindowScreenKeys = Expando<GlobalKey<MainWindowScreenState>>();

/// רוחב חלונית הכלים: ארבע קוביות בשורה; הריפוד בתוך פאנל הכלים.
const double _kToolsLauncherWidth = 440;

extension MainWindowScreenKeyX on AppWindowKeys {
  /// מפתח המסך הראשי של החלון. נוצר בגישה הראשונה וקבוע לחיי ה-[AppWindowKeys].
  GlobalKey<MainWindowScreenState> get mainWindowScreen =>
      _mainWindowScreenKeys[this] ??= GlobalKey<MainWindowScreenState>();
}

class MainWindowScreenState extends State<MainWindowScreen>
    with TickerProviderStateMixin {
  /// הסתרת הסרגלים בגלילה בטלפון (סרגל הקורא והסרגל התחתון).
  final _chromeAutoHide = ChromeAutoHideController();

  /// המסך האחרון שבו הוצגו הסרגלים.
  Screen? _chromeAutoHideScreen;

  /// מפתחות החלון — נשלפים פעם אחת, כדי שיהיו זמינים גם מ-callback-ים מאוחרים.
  late final AppWindowKeys _windowKeys = AppWindowKeys.of(context);

  // לא final: ה-controller נוצר מחדש כשציר הניווט מתחלף
  // (ראה _handleNavAxisChange) כדי למנוע מצב שבו pixel offset מהציר
  // הישן (vertical) מתפרש כעמוד שגוי בציר החדש (horizontal).
  late PageController pageController;

  // --- מצב מעבר slide בין מסכים לא-סמוכים ---
  // כדי לקבל החלקה (slide) ישירה מ"ספריה" ל"כלים" בלי שעמוד הביניים ("עיון")
  // ייראה, מציבים זמנית את מסך היעד בעמוד-השכן בכיוון התנועה, מחליקים מרחק 1,
  // ובסיום קופצים למיקום האמיתי של היעד (ה-GlobalKey מעביר את ה-Element בלי
  // בנייה מחדש, כך שה-WebView של הכלים אינו נטען מחדש).

  /// אינדקס היעד האמיתי במהלך slide חוצה (null כשאין מעבר פעיל).
  int? _transitionTargetIndex;

  /// העמוד-השכן הזמני שאליו מחליקים בפועל (current ± 1).
  int? _transitionSlotIndex;

  /// שמירה מפני מעברים חופפים (לחיצות ניווט מהירות).
  bool _isCrossSliding = false;

  late final CalendarCubit _calendarCubit;
  late final SettingsScreenController _settingsScreenController;
  late final TourCubit _tourCubit;
  ReaderLocationTracker? _readerLocationTracker;
  bool? _previousWideLayout;
  int _currentPageIndex = 0;

  // עמוד הספרייה נבנה דינמית ב-build(); LibraryBrowser הוא תמיד עמוד הספרייה
  // ומציג בעצמו את מסך ההגדרה כשאין ספרייה.
  List<Widget> _pages = [];

  // שמירת הדפים כדי שלא ייבנו מחדש
  Widget? _cachedLibraryPage;
  Widget? _cachedReadingScreen;
  Widget? _cachedSettingsPage;

  // GlobalKeys יציבים משמרים את מצב העיון וההגדרות בעת מעבר חוצה.
  final _readingScreenKey = GlobalKey<ReadingScreenState>();
  final GlobalKey _settingsScreenKey = GlobalKey();
  final GlobalKey _toolsLauncherOverlayKey = GlobalKey();

  // האם LibraryBrowser האמיתי כבר נבנה (אחרי שהמשתמש ביקש את הספרייה); עד אז
  // מוצג placeholder זול.
  bool _hasBuiltRealLibraryPage = false;

  final StartupWorkGate _startupWorkGate = StartupWorkGate();
  final IndexingRepository _indexingRepository = IndexingRepository(
    TantivyDataProvider.instance,
  );
  bool _hasCheckedAutoIndex = false;
  // עדכון הספרייה של העלייה: האינדוקס ממתין לריענון שאחריו.
  final StartupRefreshWait _startupRefreshWait = StartupRefreshWait();
  final StartupIndexingDeferral _indexingDeferral = StartupIndexingDeferral(
    TantivyDataProvider.instance.isIndexingDeferred,
  );
  // גרסת אינדקס השתנתה ⇒ אינדוקס מלא ממתין: אינדוקס חלקי אחרי העדכון מיותר,
  // וה-clearIndex של המלא היה רץ באמצעו.
  bool _startupFullReindexPending = false;
  bool _startupIndexingBeforeUpdate = false;
  // מסך הפתיחה (סמל צף) מוצג עד שתוכן הטאב הפעיל נטען, ואז החלון הקטן/השקוף
  // מתרחב לחלון המלא. ראה _scheduleSplashReveal / _revealMainWindowOnce.
  bool _initialContentReady = false;
  // אוברליי הסמל הצף מוסר רק *אחרי* שהתוכן צויר בפועל — כך הסמל גלוי ברצף
  // (בלי רגע ריק) וגם "מגשר" על זמן הציור הקר של ה-UI. נפרד מ-_initialContentReady
  // (שמפעיל את ה-Opacity של התוכן). ראה _revealMainWindowOnce.
  bool _splashOverlayVisible = true;
  // משמש כשומר re-entry: החשיפה מתבצעת אסינכרונית (presentMainWindow עם
  // await), כך ש-_initialContentReady נקבע מאוחר; הדגל הזה מונע כניסה כפולה
  // בזמן ה-await (failsafe timer + stream listener).
  bool _revealStarted = false;
  bool _hasScheduledSplashReveal = false;
  Timer? _splashFailsafeTimer;
  StreamSubscription<Object?>? _splashReadinessSubscription;
  bool _isShowingStartupManualReindexDialog = false;
  // בקשות רענון שממתינות להחלטת אינדוקס (עדכון ספרייה, otzaria://library/
  // reindex). המזהה נישא ב-RefreshLibrary ומדווח ב-completedRefreshRequestIds
  // של הרענון שקלט אותו — גם אחרי מיזוג רענונים, ולכן ההחלטה רצה על ה-state
  // שנושא בפועל את הספרים שהשתנו.
  int _nextIndexRequestId = 1;
  final Map<int, RefreshIndexRequest> _pendingIndexRequests = {};
  bool _isShowingFullDownloadDialog = false;
  bool _isSearchOpen = false;
  bool _isFindRefOpen = false;
  bool _isReadingSettingsPanelOpen = false;
  bool _isToolsLauncherOpen = false;
  _SidePanel? _sidePanel;
  bool _isSidePanelOpen = false;
  int _sidePanelGeneration = 0;
  bool _keptSelectionForPanel = false;
  SearchingTab? _panelExistingTab;
  SearchingTab? _panelEditTab;
  SearchMode? _panelSearchMode;
  final GlobalKey _sidePanelOverlayKey = GlobalKey();

  /// חלונית ההיסטוריה/סימניות/שולחנות העבודה. המפתח שומר על מצבה במעבר בין
  /// חלונית צפה לעמודה נעוצה.
  TitleBarFlyoutKind? _flyout;
  bool _flyoutPinned = false;
  bool _flyoutDocked = false;
  double? _flyoutAnchorRight;
  double _flyoutTop = AppTokens.spaceSM;
  final GlobalKey _flyoutContentKey = GlobalKey();
  final GlobalKey _bodyStackKey = GlobalKey();
  // המסך האחרון שנפתח במשגר; נשמר גם בסגירה, כדי שאנימציית הסגירה לא תחליף תוכן.
  ToolsLauncherSection _launcherSection = ToolsLauncherSection.tools;
  bool _openGenesisForTour = false;
  bool _tourStartedAutomaticallyThisLaunch = false;
  OverlayEntry? _tourOverlayEntry;
  bool _tourOverlayInsertScheduled = false;
  bool _tourOpenedOverflowMenu = false;
  late Screen _lastScreen;
  late SettingsState _prevSettingsState;
  late IndexUpdateMode _indexUpdateMode;
  // עוקב אחר מצב הלוח הקודם לצורך dispatch ספציפי
  CalendarState? _prevCalendarState;

  // דיאלוגי התקנת תוספים מוצגים אחד-אחד: כמה בקשות במקביל (קישורי עומק
  // מרובים) נכנסות לתור, והבא נפתח רק כשהקודם נסגר — אחרת הם נערמים זה על זה.
  late final SequentialDialogQueue<PluginSystemState>
  _pluginInstallDialogQueue = SequentialDialogQueue(_showPluginInstallDialog);

  bool _hasInitializedPageController = false;

  /// מונע הערמת פופאפים כשמגיעים כמה קישורי `info` בזה אחר זה.
  bool _isShowingInfoReport = false;
  bool _isShowingAppReport = false;
  bool _isShowingReportsManagement = false;
  bool _isShowingDonation = false;
  // השירות של התהליך; החלון רק פותח את מה שהוא מפנה אליו.
  ExternalActivationService? _externalActivationService;

  static const List<
    ({
      Screen? screen,
      IconData icon,
      IconData iconFilled,
      String label,
      String? shortcutKey,
    })
  >
  _navData = [
    (
      screen: Screen.library,
      icon: FluentIcons.library_24_regular,
      iconFilled: FluentIcons.library_24_filled,
      label: 'ספרייה',
      shortcutKey: 'key-shortcut-open-library-browser',
    ),
    (
      screen: Screen.find,
      icon: OtzariaIcons.book_search_24_regular,
      iconFilled: OtzariaIcons.book_search_24_filled,
      label: 'איתור',
      shortcutKey: 'key-shortcut-open-find-ref',
    ),
    (
      screen: Screen.reading,
      icon: OtzariaIcons.book_open_iyun_24_regular,
      iconFilled: OtzariaIcons.book_open_iyun_24_filled,
      label: 'עיון',
      shortcutKey: 'key-shortcut-open-reading-screen',
    ),
    (
      screen: Screen.search,
      icon: OtzariaIcons.search_empty_24_regular,
      iconFilled: OtzariaIcons.search_empty_24_filled,
      label: 'חיפוש',
      shortcutKey: 'key-shortcut-open-new-search',
    ),
    // screen: null — "כלים" אינו מסך אלא פותח את פאנל המשגר.
    (
      screen: null,
      icon: FluentIcons.apps_24_regular,
      iconFilled: FluentIcons.apps_24_filled,
      label: 'כלים',
      shortcutKey: 'key-shortcut-open-more',
    ),
    // גם "הרחבות" פותח את המשגר, עם התוספים שלא אומתו בלבד.
    (
      screen: null,
      icon: FluentIcons.puzzle_piece_24_regular,
      iconFilled: FluentIcons.puzzle_piece_24_filled,
      label: 'הרחבות',
      shortcutKey: null,
    ),
    (
      screen: Screen.settings,
      icon: FluentIcons.settings_24_regular,
      iconFilled: FluentIcons.settings_24_filled,
      label: 'הגדרות',
      shortcutKey: 'key-shortcut-open-settings',
    ),
  ];

  /// אינדקס "כלים" בתוך `_navData` — הראשון מבין שני הפריטים שאינם מסך.
  static final int _toolsNavIndex = _navData.indexWhere(
    (d) => d.screen == null,
  );

  /// אינדקס "הרחבות", מיד אחרי "כלים". הוא מוצג תמיד.
  static final int _extensionsNavIndex = _toolsNavIndex + 1;

  /// האם לחיצה על פריט הניווט [index] אמורה לסגור את פאנל הכלים. כל פריט הוא
  /// מסך — פרט ל"כלים" ול"הרחבות", שרק מחליפים את מצב הפאנל.
  @visibleForTesting
  static bool shouldCloseToolsLauncherOnNavTap(int index) =>
      index >= 0 && index < _navData.length && _navData[index].screen != null;

  /// אינדקס "הגדרות" בתוך `_navData`. תוספים מוצמדים-לסרגל מוזרקים
  /// _אחרי_ פריט הכלים ו_לפני_ פריט ההגדרות.
  static final int _settingsNavIndex = _navData.indexWhere(
    (d) => d.screen == Screen.settings,
  );

  /// `buildWhen` עבור `BlocBuilder<PluginSystemBloc, PluginSystemState>` —
  /// בנוי מחדש רק כשרשימת מזהי התוספים המוצמדים-לסרגל משתנה (סינון יציב).
  @visibleForTesting
  static bool pinnedNavRailIdsChanged(
    PluginSystemState prev,
    PluginSystemState curr,
  ) {
    // מצבי ביניים (דיאלוג הרשאות, טעינה) אינם "אין תוספים" - הסרגל נשאר כפי שהיה.
    if (curr is! PluginSystemLoaded) return false;
    final prevPlugins = prev is PluginSystemLoaded
        ? prev.pluginsPinnedToNavRail
        : const <InstalledPlugin>[];
    final currPlugins = curr.pluginsPinnedToNavRail;
    if (prevPlugins.length != currPlugins.length) return true;
    for (var i = 0; i < prevPlugins.length; i++) {
      final p = prevPlugins[i];
      final c = currPlugins[i];
      if (p.pluginId != c.pluginId ||
          p.manifest.toolTabTitle != c.manifest.toolTabTitle ||
          p.manifest.toolTabIconName != c.manifest.toolTabIconName) {
        return true;
      }
    }
    // גם rebuild כשמשתנה מספר הפלאגינים הגלויים בכלים (לטובת _isAllToolsHidden)
    final prevVisible = prev is PluginSystemLoaded
        ? prev.plugins
              .where(
                (p) =>
                    p.enabled &&
                    p.showInTools &&
                    p.hasToolPage &&
                    !p.pinnedToNavRail,
              )
              .length
        : -1;
    final currVisible = curr.plugins
        .where(
          (p) =>
              p.enabled && p.showInTools && p.hasToolPage && !p.pinnedToNavRail,
        )
        .length;
    return prevVisible != currVisible;
  }

  /// מחזיר את רשימת התוספים המוצמדים-לסרגל מתוך ה-state, או רשימה ריקה כשאין.
  /// במצב 'מנותק' תוספים שדורשים אינטרנט מסוננים החוצה.
  static List<InstalledPlugin> _pinnedNavRailFromState(
    PluginSystemState state,
    bool isOfflineMode,
  ) {
    if (state is! PluginSystemLoaded) return const <InstalledPlugin>[];
    return state.pluginsPinnedToNavRail.filterForOfflineMode(isOfflineMode);
  }

  /// מחזיר `true` כאשר כל הכלים המובנים מוסתרים וגם אין תוסף מותקן ומופעל
  /// המוצג במסך הכלים. במצב זה אין טעם להציג את פריט "כלים" בסרגל הניווט.
  static bool _isAllToolsHidden(
    SettingsState settingsState,
    PluginSystemState pluginState,
  ) {
    final allBuiltInsHidden = kBuiltInToolsCatalog.every(
      (m) => settingsState.hiddenBuiltInToolIds.contains(m.toolId),
    );
    if (!allBuiltInsHidden) return false;
    if (pluginState is! PluginSystemLoaded) return true;
    return pluginState.plugins
        .where(
          (p) =>
              p.enabled && p.showInTools && p.hasToolPage && !p.pinnedToNavRail,
        )
        .isEmpty;
  }

  /// מזהה הכלי שהכרטיסיה הפעילה מציגה, או `null` אם אינה כרטיסיית כלי.
  /// מזין את הדגשת הפריטים המוצמדים בסרגל הניווט.
  static String? _activeToolIdOf(TabsState state) {
    final pane = state.activePane;
    return pane is ToolTab ? pane.toolId : null;
  }

  /// אינדקס "הגדרות" בפועל בתוך ה-bar destinations, בהתחשב בהסתרת כלים.
  static int _effectiveSettingsNavIndex(bool hideTools) =>
      hideTools ? _settingsNavIndex - 1 : _settingsNavIndex;

  /// אינדקס ב-`_navData` של יעד [barIndex] בסרגל, כש"כלים" מוסתר.
  static int _navIndexOfBarIndex(int barIndex, {required bool hideTools}) =>
      hideTools && barIndex >= _toolsNavIndex ? barIndex + 1 : barIndex;

  /// אינדקס היעד של המשגר הפתוח בסרגל, או `null` כשהוא סגור.
  int? _openLauncherBarIndex({required bool hideTools}) {
    if (!_isToolsLauncherOpen) return null;
    if (_launcherSection == ToolsLauncherSection.extensions) {
      return hideTools ? _extensionsNavIndex - 1 : _extensionsNavIndex;
    }
    return hideTools ? null : _toolsNavIndex;
  }

  /// מאחד כלים מובנים מוצמדים לסרגל ותוספים מוצמדים לסרגל לרשימה אחת
  /// לפי הסדר: כלים מובנים תחילה, אחריהם תוספים. כלים מובנים מסוננים
  /// לפי [SettingsState.hiddenBuiltInToolIds] כדי לוודא שכלי מוסתר לא
  /// יופיע בסרגל גם אם הוצמד בעבר.
  static List<_PinnedToolNavItem> _resolvePinnedItems({
    required PluginSystemState pluginState,
    required Set<String> pinnedBuiltInIds,
    required Set<String> hiddenBuiltInIds,
    required bool isOfflineMode,
    List<String> builtInToolsOrder = const [],
  }) {
    final builtIns = orderedBuiltInTools(builtInToolsOrder)
        .where(
          (m) =>
              pinnedBuiltInIds.contains(m.toolId) &&
              !hiddenBuiltInIds.contains(m.toolId),
        )
        .map(_PinnedToolNavItem.fromBuiltIn);
    final plugins = _pinnedNavRailFromState(
      pluginState,
      isOfflineMode,
    ).map(_PinnedToolNavItem.fromPlugin);
    return [...builtIns, ...plugins];
  }

  /// מזהי הכלים המוצמדים לסרגל הניווט, בסדר התצוגה. עוטף [_resolvePinnedItems]
  /// כדי שהסדר יהיה בר-בדיקה בלי לחשוף את טיפוס הפריט הפרטי.
  @visibleForTesting
  static List<String> pinnedToolIdsForNavRail({
    required PluginSystemState pluginState,
    required Set<String> pinnedBuiltInIds,
    required Set<String> hiddenBuiltInIds,
    required bool isOfflineMode,
    List<String> builtInToolsOrder = const [],
  }) => _resolvePinnedItems(
    pluginState: pluginState,
    pinnedBuiltInIds: pinnedBuiltInIds,
    hiddenBuiltInIds: hiddenBuiltInIds,
    isOfflineMode: isOfflineMode,
    builtInToolsOrder: builtInToolsOrder,
  ).map((item) => item.toolId).toList();

  /// האם לדלג על בניית קטלוג הספרייה בעלייה.
  ///
  /// ⚠️ רק בחלון Dart שנפתח עם כרטיסיה: המשתמש רואה ספר, לא את הספרייה,
  /// ובניית הקטלוג מעכבת את החשיפה בכ-700ms. `LibraryBrowser` טוען אותו
  /// ב-`initState` שלו כשנכנסים אליו, ולכן שום דבר לא אובד.
  bool get _skipsEagerLibraryLoad =>
      !_role.isPrimaryView && _role.openedWithTab;

  /// עבודה של bloc ברמת התהליך: עם חלונות Dart כל המסכים מאזינים לו.
  bool get _ownsSharedLibraryUpdate => _duties.isProcessOwner;

  /// דיאלוג שנולד מ-bloc משותף מוצג רק בחלון שהמשתמש עובד בו.
  bool get _showsSharedPrompts => identical(AppWindowKeys.current, _windowKeys);

  /// תפקיד החלון והעבודה פר-תהליך שלו; נקראים פעם אחת, ב-[initState].
  late final AppWindowRole _role;
  late final ProcessDuties _duties;

  StreamSubscription<Object?>? _semanticWorkStatusSub;
  SemanticWorkStatusReporter? _semanticWorkStatus;
  ExternalLinkWorkStatusReporter? _externalLinkWorkStatus;

  SemanticWorkStatusReporter _createSemanticWorkStatus() {
    final cubit = context.read<WorkStatusCubit>();
    return SemanticWorkStatusReporter(
      upsert: cubit.upsert,
      remove: cubit.remove,
      onCancel: () =>
          unawaited(SemanticSearchRepository.instance.cancelDownload()),
      onRetry: () =>
          unawaited(SemanticSearchRepository.instance.enableAndDownload()),
    );
  }

  @override
  void initState() {
    super.initState();
    StartupTimeline.instance.markOnce('mainScreenInit');
    _role = AppWindowScope.roleOf(context);
    _duties = ProcessDuties.of(context);
    _prevSettingsState = context.read<SettingsBloc>().state;
    _indexUpdateMode = _prevSettingsState.indexUpdateMode;
    // מאזין לזרם סטטי בלבד: המאגר הסמנטי לא נוצר עד שמשתמשים בו.
    _semanticWorkStatusSub = SemanticSearchRepository.sharedAvailabilityChanges
        .listen((availability) {
          if (!mounted) return;
          (_semanticWorkStatus ??= _createSemanticWorkStatus()).update(
            availability,
          );
        });
    final workStatus = context.read<WorkStatusCubit>();
    _externalLinkWorkStatus = ExternalLinkWorkStatusReporter(
      repository: ExternalLinkRepository.instance,
      upsert: workStatus.upsert,
      remove: workStatus.remove,
    );
    _calendarCubit = CalendarCubit(
      uploadsUnsyncedGoogleEvents: () => _duties.isProcessOwner,
    );
    _settingsScreenController = SettingsScreenController();
    _tourCubit = TourCubit();
    // ה-singletons האלה שייכים לחלון הראשי; חלון Dart אינו דורס אותם.
    if (!_role.isViewWindow) {
      LibraryChangesNotes.instance.beforeAutoShow = _tourFinished;
    }
    // פר-תהליך, כמו עדכון הספרייה: שני חלונות היו מורידים לאותו נתיב.
    if (_duties.isProcessOwner) {
      DbReadWorker.corruptDatabaseDetected.addListener(
        _corruptLibraryDbChanged,
      );
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _corruptLibraryDbChanged(),
      );
    }
    _lastScreen = context.read<NavigationBloc>().state.currentScreen;
    _windowKeys.tabThumbnails.retainOnly(context.read<TabsBloc>().state.tabs);

    // כשהמסך ההתחלתי אינו קריאה (אין טאבים שמורים) אין ספר להמתין לו, ולכן
    // אין סיבה להסתיר את התוכן: הוא נצבע כבר מהפריים הראשון — בעוד החלון
    // מוסתר וה-splash הנייטיבי מוצג — כך שהציור הקר (קומפילציית shaders,
    // אטלס גופנים) מתרחש מאחורי הסמל. בלי זה התוכן עטוף Opacity(0) שמדלג
    // על הציור כליל, הציור הקר מתחיל רק ברגע החשיפה, והסמל (fade-out קבוע
    // של ~90ms על thread נייטיבי חסין-עומס) נעלם לפני שהפריים הראשון הספיק
    // להתרסטר — והמשתמש רואה פער ריק בין היעלמות הסמל להופעת החלון.
    // LoadLibrary משוגר כאן מאותה סיבה: אין שאילתת תוכן ספר שהוא עלול לעכב,
    // ועדיף שמסך הספרייה ייחשף כשהקטלוג כבר בבנייה.
    if (_lastScreen != Screen.reading ||
        context.read<NavigationBloc>().state.startsEmpty) {
      _initialContentReady = true;
      _splashOverlayVisible = false;
      // ⚠️ חלון שנפתח עם כרטיסיה מדלג: המסך עוד לא התחלף לקריאה, אבל
      // הוא בדרך לשם, ובניית הקטלוג כאן רק מעכבת את החשיפה בכ-700ms.
      if (!_skipsEagerLibraryLoad) {
        context.read<LibraryBloc>().add(LoadLibrary());
      }
    }

    PluginPageLauncher.instance.register(_windowKeys, _openPluginPage);
    PluginPageLauncher.instance.registerInstanceOpener(
      _windowKeys,
      _openPluginInstance,
      titledOpener: _openPluginInstance,
      endOpener: (id) => mounted
          ? openPluginToolInstanceById(context, id, insertAdjacent: false)
          : null,
      hasOpenTab: _hasOpenPluginTab,
      hasOpenInstance: (key) =>
          mounted &&
          context.read<TabsBloc>().state.tabs.any(
            (tab) => ToolTab.visiblePluginInstancesOf(tab).contains(key),
          ),
    );
    ToolsLauncherController.instance.register(_windowKeys, _openToolsLauncher);
    TitleBarFlyoutController.instance.register(_windowKeys, _toggleFlyout);

    // הצגת פופאפ פרסומת אחרי 5 שניות
    WidgetsBinding.instance.addPostFrameCallback((_) {
      // אתחול tracker למעקב אחרי מיקום הקריאה
      if (mounted) {
        _readerLocationTracker = ReaderLocationTracker(
          tabsBloc: context.read<TabsBloc>(),
        );
      }
      PluginFixedPageEvents.install();

      // ⚠️ המארח בלבד: הניקוז הוא rename אטומי, וכשכל החלונות מנטרים
      // הזוכה שרירותי — לפעמים חלון שהמשתמש סגר קפץ בחזרה למסך.
      if (_duties.isProcessOwner) {
        unawaited(_initializeExternalActivationMonitoring());
      } else if (_role.isViewWindow && mounted) {
        // חלון Dart אינו מנקז; המארח מפנה אליו כשהוא החלון הפעיל.
        final service = _externalActivationService = context
            .read<ExternalActivationService>();
        service.attachViewWindow(
          _windowKeys.id,
          _handleExternalActivationUriString,
          isVisible: AppWindowScope.controllerOf(context).isVisible,
        );
      }

      // כרטיסיות שנטענו לפני שהמאזין נרשם לא היו מגיעות ל-Jump List.
      if (mounted) {
        WindowsJumpListService.instance.updateWindow(
          _windowKeys.id,
          context.read<TabsBloc>().state.tabs,
        );
      }

      _tourCubit.registerSession();

      // ⚠️ פר-תהליך: מונה ההפעלות שמכתיב מתי הפופאפ מוצג עולה פר-חלון,
      // והפופאפ עצמו הופיע בכל חלון שנפתח.
      if (_duties.isProcessOwner) {
        AdPopupDialog.showIfNeeded(
          context,
          shouldSkip: () => _tourStartedAutomaticallyThisLaunch,
        );
      }

      // רענון plugin calendar events עם scope אמיתי לאחר שה-context מוכן.
      // הטעינה הראשונית ב-_initializeCalendar נקראה בלי workspace/book IDs —
      // כאן אנחנו מתקנים זאת עם ה-state שמזומן כעת.
      if (!mounted) return;
      try {
        final workspaceId = context
            .read<WorkspaceBloc>()
            .state
            .activeWorkspaceId;
        final currentTab = context.read<TabsBloc>().state.currentTab;
        _calendarCubit.refreshPluginEvents(
          currentWorkspaceId: workspaceId,
          currentBookId: currentTab?.title,
          currentBookUid: _readingPaneBookUid(currentTab),
        );
      } catch (e) {
        debugPrint('⚠️ refreshPluginEvents failed after init: $e');
      }
    });

    // Setup fullscreen sync with window manager
    _setupFullscreenSync();

    // Listen to calendar changes for plugin dispatch
    var lastDispatchedCity = _calendarCubit.state.selectedCity;
    var lastDispatchedDate = _calendarCubit.state.selectedGregorianDate
        .toIso8601String();
    _calendarCubit.stream.listen((state) {
      // הקוביט משדר גם על שינויים שאינם בתאריך (אירועים, עיר).
      final date = state.selectedGregorianDate.toIso8601String();
      if (date != lastDispatchedDate) {
        lastDispatchedDate = date;
        PluginRuntimeDispatcher.instance.dispatchEvent(
          'calendar.date_changed',
          {'date': date},
        );
      }
      // שינוי העיר הנבחרת — אירוע נפרד, נשלח רק כשהעיר באמת משתנה
      if (state.selectedCity != lastDispatchedCity) {
        lastDispatchedCity = state.selectedCity;
        PluginRuntimeDispatcher.instance.dispatchEvent(
          'calendar.city_changed',
          {'city': state.selectedCity},
        );
      }
    });

    // NOTE: Background sync is now triggered by LibraryBloc listener
    // (see MultiBlocListener) to avoid DB lock contention during library loading.

    // מתזמן את חשיפת החלון המלא (במקום ה-splash הקטן/השקוף) אחרי שהטאב הפעיל
    // נטען. נדחה לפוסט-פריים כדי שהטאב הפעיל יספיק לשלוח את LoadContent שלו.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduleSplashReveal();
    });

    // רשת ביטחון: אם תוכן הספר לא ייטען (bloc תקוע) — לא נשאיר את המשתמש
    // תקוע במסך הפתיחה. failsafe בלבד; מבוטל בזרימה תקינה וב-dispose.
    _splashFailsafeTimer = Timer(const Duration(seconds: 8), () {
      StartupTimeline.instance.mark('reveal:failsafe');
      _revealMainWindowOnce();
    });
  }

  /// ספר מצורף נטען אחרי החשיפה כדי לא לפתוח SQLite סינכרוני לפני הציור.
  /// בספרי טקסט אחרים ממתינים לטעינה או לשגיאה לפני החשיפה.
  void _scheduleSplashReveal() {
    // _revealStarted (ולא _initialContentReady) כשומר: במסך שאינו קריאה
    // התוכן כבר נצבע מהפריים הראשון (_initialContentReady=true מ-initState),
    // אבל החלון עצמו עדיין מוסתר וממתין ל-presentMainWindow שכאן.
    if (_hasScheduledSplashReveal || _revealStarted) return;
    if (!mounted) return;

    final navigationState = context.read<NavigationBloc>().state;
    final currentTab = context.read<TabsBloc>().state.currentTab;

    // במסך קריאה הטאבים מאוכלסים אסינכרונית (TabsBloc.LoadTabs /
    // WorkspaceBloc.ReplaceAllTabs), כך שב-post-frame הראשון currentTab עדיין
    // null. לא חושפים עדיין — ה-listener של TabsBloc יקרא לנו שוב.
    if (navigationState.currentScreen == Screen.reading &&
        currentTab == null &&
        !navigationState.startsEmpty) {
      StartupTimeline.instance.markOnce('reveal:tabsPending');
      return;
    }

    _hasScheduledSplashReveal = true;

    // בטאב מפוצל ממתינים לחלונית הפעילה: הצומת העוטף אינו ספר, ובלי זה החלון
    // נחשף לפני שהספר שבחלונית נטען.
    final pendingPane = context.read<TabsBloc>().state.activePane;
    final shouldWaitForBook =
        navigationState.currentScreen == Screen.reading &&
        pendingPane is TextBookTab &&
        !pendingPane.book.source.isAttached &&
        pendingPane.bloc.state is! TextBookLoaded &&
        pendingPane.bloc.state is! TextBookError;

    if (shouldWaitForBook) {
      StartupTimeline.instance.mark('waitingForActiveBook');
      _revealWhen(
        pendingPane.bloc.stream,
        (state) => state is TextBookLoaded || state is TextBookError,
        'activeBookLoaded',
      );
      return;
    }

    final libraryBloc = context.read<LibraryBloc>();
    if (_role.isPrimaryView &&
        WindowPersistence.splashMode &&
        navigationState.currentScreen == Screen.library &&
        !navigationState.isLibraryEmpty &&
        libraryBloc.state.isLoading) {
      StartupTimeline.instance.mark('waitingForLibrary');
      _revealWhen(
        libraryBloc.stream,
        (state) => !state.isLoading,
        'libraryLoaded',
      );
    } else {
      StartupTimeline.instance.mark(
        'reveal:immediate:${pendingPane?.runtimeType ?? currentTab.runtimeType}',
      );
      _revealMainWindowOnce();
    }
  }

  /// חושף כשמצב ב-[states] עונה על [isReady], כשהזרם נסגר או בשגיאה.
  void _revealWhen<S>(
    Stream<S> states,
    bool Function(S state) isReady,
    String readyMark,
  ) {
    void finish() {
      StartupTimeline.instance.mark(readyMark);
      _revealMainWindowOnce();
    }

    _splashReadinessSubscription = states.listen(
      (state) {
        if (isReady(state)) finish();
      },
      onDone: finish,
      onError: (_) => finish(),
      cancelOnError: false,
    );
  }

  /// מרחיב את החלון לגודל המלא ואז חושף את התוכן. idempotent.
  void _revealMainWindowOnce() {
    if (_revealStarted) return;
    _revealStarted = true;
    _splashFailsafeTimer?.cancel();
    _splashFailsafeTimer = null;
    _splashReadinessSubscription?.cancel();
    _splashReadinessSubscription = null;

    if (!mounted) {
      _initialContentReady = true;
      return;
    }

    // נתיב קצה (failsafe): אם הגענו לכאן דרך הטיימר בעוד אנחנו במסך קריאה ללא
    // טאב (שחזור הטאבים נתקע/נכשל >8 שניות), אסור לחשוף מסך עיון ריק. מנווטים
    // למסך הספרייה — מסך שימושי. במסלול הרגיל currentTab כבר קיים, ולכן זה
    // לא יקרה.
    final navState = context.read<NavigationBloc>().state;
    final hasActiveTab = context.read<TabsBloc>().state.currentTab != null;
    if (navState.currentScreen == Screen.reading &&
        !hasActiveTab &&
        !navState.startsEmpty) {
      context.read<NavigationBloc>().add(
        const NavigateToScreen(Screen.library),
      );
    }

    // חשיפה (הגבולות והמסגרת הסופיים כבר הוחלו מוקדם, בעוד החלון מוסתר —
    // ראה _initializeProcessSingletons):
    //   1. חושפים את התוכן (Opacity 0→1) ומסירים את אוברליי ה-splash של Flutter
    //      *באותו setState* — כך הפריים שמצויר נקי מהסמל הישן (אחרת, בעומס
    //      האתחול, הסרה ב-setState נפרד מתעכבת והסמל הישן מהבהב במרכז החלון).
    //   2. ממתינים שהפריים יצויר, ואז מציגים את החלון (presentMainWindow). ב-
    //      Windows הסמל הנייטיב מתחיל fade-out כשהפריים בגודל הסופי מוצג בפועל.
    //   3. רק אז משגרים את LoadLibrary: בניית הקטלוג (~300ms CPU על ה-main
    //      isolate) נדחתה לכאן כדי שלא תתחרה בשאילתת תוכן הספר הפעיל ולא
    //      בציור פריים החשיפה. ה-endOfFrame הנוסף לפני השיגור נותן לפריים
    //      ה-relayout של המיקסום (שעשוי להימשך יותר מפריים אחד) להסתיים לפני
    //      שהקטלוג תופס את ה-main isolate. ה-bloc חי ברמת AppBootstrap, ולכן
    //      בטוח לשגר אליו גם אם המסך כבר לא mounted.
    final libraryBloc = context.read<LibraryBloc>();
    unawaited(() async {
      if (!mounted) {
        _initialContentReady = true;
        _splashOverlayVisible = false;
        await _presentWindow();
        await WidgetsBinding.instance.endOfFrame;
        if (!_skipsEagerLibraryLoad) libraryBloc.add(LoadLibrary());
        return;
      }
      // במסך שאינו קריאה התוכן כבר נצבע מהפריים הראשון (ראה initState) ואין
      // צורך ב-setState; ה-endOfFrame עדיין נותן לפריים תלוי-ועומד להסתיים.
      if (!_initialContentReady || _splashOverlayVisible) {
        setState(() {
          _initialContentReady = true;
          _splashOverlayVisible = false;
        });
      }
      StartupTimeline.instance.mark('reveal:contentShown');
      await WidgetsBinding.instance.endOfFrame;
      StartupTimeline.instance.mark('reveal:firstFrame');
      await _presentWindow();
      await WidgetsBinding.instance.endOfFrame;
      if (!_skipsEagerLibraryLoad) libraryBloc.add(LoadLibrary());
    }());
  }

  /// חלון Dart נחשף לבד בפריים הראשון שלו; [presentMainWindow] הוא של החלון
  /// הראשי (show, maximize שמור, סגירת ה-splash).
  Future<void> _presentWindow() =>
      _role.isViewWindow ? Future<void>.value() : presentMainWindow();

  /// התצוגה (החלון) של המסך; הנראות של התוספים נשמרת לפיה.
  int? _viewId;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _viewId = View.maybeOf(context)?.viewId;

    // אתחול PageController פעם אחת עם initialPage הנכון
    if (!_hasInitializedPageController) {
      _hasInitializedPageController = true;
      final initialScreen = context.read<NavigationBloc>().state.currentScreen;
      _currentPageIndex = _pageIndexForScreen(initialScreen) ?? 0;
      pageController = PageController(initialPage: _currentPageIndex);
    }
  }

  /// Initialize background file sync AFTER library is loaded.
  /// This avoids DB lock contention that caused 17s delays.
  void _initializeBackgroundSync() {
    // ⚠️ פר-תהליך: הסנכרון כותב ל-`seforim.db` ול-`user_books.db` המשותפים.
    if (!_duties.isProcessOwner) return;
    BackgroundSyncInitializer.initializeAfterDelay(
      delaySeconds: 2, // Small delay to let UI settle after library load
      onComplete: (result) {
        if (!mounted) return;
        if (result.addedBooks > 0 || result.updatedBooks > 0) {
          debugPrint(
            '📚 סנכרון קבצים הושלם: ${result.addedBooks} ספרים חדשים, '
            '${result.updatedBooks} עודכנו',
          );

          // Refresh the library browser to show new books
          try {
            context.read<LibraryBloc>().add(
              RefreshLibrary(
                changedBookKeys: {
                  for (final id in result.updatedBookIds)
                    BookIdentity.userBookKey(id),
                },
              ),
            );
          } catch (e) {
            debugPrint('Could not refresh library: $e');
          }
        }
      },
    );
  }

  void _tryStartDeferredStartupWork() {
    // סנכרון הרקע כותב ל-seforim.db — ממתינים לאימות ה-DB שנדחה מהעלייה
    // (ראה startupRecoveryVerified).
    unawaited(startupRecoveryVerified.then((_) => _startDeferredStartupWork()));
  }

  void _startDeferredStartupWork() {
    if (!mounted) return;
    tryStartDeferredStartupWork(
      gate: _startupWorkGate,
      startBackgroundSync: _initializeBackgroundSync,
    );
  }

  bool _shouldCheckLibraryUpdateAtStartup() {
    final navigationState = context.read<NavigationBloc>().state;
    // בלי seforim.db הבדיקה נכשלת בפתיחת ה-DB (SqliteException 14).
    return navigationState.hasCheckedLibrary &&
        !navigationState.isLibraryEmpty &&
        (Settings.getValue<bool>(SettingsRepository.keyAutoSync) ?? true) &&
        context.read<SettingsBloc>().state.canUseSoftwareAndBookUpdates &&
        // ⚠️ פר-תהליך: שני חלונות היו מורידים לאותו נתיב ונלחמים על seforim.db.
        _duties.isProcessOwner &&
        isAutoUpdateCheckDue(SettingsRepository.keyLastLibraryUpdateCheck);
  }

  Future<void> _tourFinished() async {
    if (!_tourCubit.state.isActive) return;
    await _tourCubit.stream.firstWhere((state) => !state.isActive);
  }

  Future<bool> _confirmLibraryMirrorUpdate(String mirrorPath) async {
    if (!mounted) return false;
    final confirmed = await showTwoActionsDialog(
      context: context,
      title: LibraryMessages.mirrorUpdateConfirmTitle,
      content: LibraryMessages.mirrorUpdateConfirmBody(mirrorPath),
      confirmText: LibraryMessages.mirrorUpdateConfirm,
    );
    return confirmed == true;
  }

  /// מסתיים כשהספרייה נטענה ואומתה בעלייה; `false` כשאין ספרייה מותקנת או
  /// שלא נטענה תוך כמה דקות, כדי שהמבקש לא ימתין לעולם.
  Future<bool> _whenLibraryReadyForUpdate() => _libraryReadyForUpdate().timeout(
    const Duration(minutes: 2),
    onTimeout: () => false,
  );

  Future<bool> _libraryReadyForUpdate() async {
    await startupRecoveryVerified;
    if (!mounted) return false;
    final navigation = context.read<NavigationBloc>();
    final loaded = navigation.state.hasCheckedLibrary
        ? navigation.state
        : await navigation.stream.firstWhere(
            (s) => s.hasCheckedLibrary,
            orElse: () => navigation.state,
          );
    return mounted && loaded.hasCheckedLibrary && !loaded.isLibraryEmpty;
  }

  /// מריץ את עדכון הספרייה וממתין לסיומו, כולל ריענון הספרייה שאחריו.
  Future<void> _runStartupLibraryUpdate(
    library_model.Library library, {
    required bool indexingFollowsUpdate,
  }) async {
    await startupRecoveryVerified;
    if (!mounted) return;
    final bloc = context.read<LibraryUpdateBloc>();
    final autoIndexingFollows =
        indexingFollowsUpdate &&
        context.read<SettingsBloc>().state.indexUpdateMode.isAutomatic;
    _startupFullReindexPending =
        autoIndexingFollows &&
        await _indexingRepository.requiresManualReindex(library);
    // בלי הדגל החיפוש לא מזהיר שספרים חסרים עד שהאינדוקס יתחיל אחרי העדכון.
    _indexingDeferral.flag.value =
        _startupFullReindexPending ||
        (autoIndexingFollows &&
            await _indexingRepository.hasUnindexedBooks(library));
    if (!mounted) return;
    final refresh = _startupRefreshWait.begin();
    try {
      final settled = bloc.stream.firstWhere(libraryUpdateSettledForIndexing);
      bloc.add(const StartLibraryUpdate(automatic: true));
      final result = await settled;
      // אותו תנאי שבו ה-listener של LibraryUpdateBloc שולח RefreshLibrary.
      final refreshRequested =
          result.hasUpdate &&
          (result.status == LibraryUpdateStatus.completed ||
              result.status == LibraryUpdateStatus.error);
      // ספרים שהעדכון הוסיף או שינה חסרים באינדקס עד שהאינדוקס יתחיל.
      if (refreshRequested && autoIndexingFollows) {
        _indexingDeferral.flag.value = true;
      }
      if (refreshRequested) await refresh;
    } finally {
      _startupRefreshWait.cancel();
    }
  }

  /// בזמן סיור האינדוקס רץ מיד כדי שהחיפוש בו יעבוד; העדכון ממתין לסיומו.
  Future<void> _runStartupSequence(library_model.Library library) async {
    final tourActive = _tourCubit.state.isActive;
    _startupIndexingBeforeUpdate = tourActive;
    if (tourActive) _startupWorkGate.holdDeferredWork();
    try {
      await runStartupIndexingSequence(
        tourActive: tourActive,
        resolveIndexing: () async {
          await resolveStartupIndexingNonFatal(
            gate: _startupWorkGate,
            resolve: () async {
              if (!mounted) return;
              final freshLibrary = await DataRepository.instance.library;
              if (!mounted || !context.mounted) return;
              await _resolveStartupIndexing(context, freshLibrary);
            },
            onError: (error, stackTrace) => debugPrint(
              'Startup indexing decision failed: $error\n$stackTrace',
            ),
          );
          _tryStartDeferredStartupWork();
        },
        waitForIndexing: () =>
            mounted ? _startupWorkGate.indexingSettled : Future<void>.value(),
        previewIndexStatus: () async {
          // בדיקה זולה בזיכרון; ההחלטה להתחיל אינדוקס נשארת אחרי העדכונים.
          // חלון משני אינו מעדכן, וההחלטה שלו באה מיד.
          if (!_duties.isProcessOwner) return;
          final freshLibrary = await DataRepository.instance.library;
          if (!mounted || !context.mounted) return;
          context.read<IndexingBloc>().add(CheckIndexStatus(freshLibrary));
        },
        runUpdates: () async {
          try {
            await runStartupUpdatesBeforeIndexing(
              shouldCheckLibraryUpdate: _shouldCheckLibraryUpdateAtStartup,
              tourFinished: _tourFinished,
              isSoftwareUpdateAvailable: initialSoftwareUpdateAvailable,
              runLibraryUpdate: () => _runStartupLibraryUpdate(
                library,
                indexingFollowsUpdate: !tourActive,
              ),
            );
          } catch (error, stackTrace) {
            debugPrint('Startup library update failed: $error\n$stackTrace');
          }
        },
        onFinished: () {
          if (!mounted) return _indexingDeferral.clear();
          final indexingBloc = context.read<IndexingBloc>();
          _indexingDeferral.releaseWhenStarted(
            indexingBloc.state,
            indexingBloc.stream,
          );
        },
      );
    } finally {
      if (tourActive) {
        _startupWorkGate.releaseDeferredWork();
        _tryStartDeferredStartupWork();
      }
    }
  }

  /// Setup synchronization between window fullscreen state and settings
  void _setupFullscreenSync() {
    if (kIsWeb ||
        (!Platform.isWindows && !Platform.isLinux && !Platform.isMacOS)) {
      return;
    }
    // ה-listener הוא של החלון הראשי.
    if (_role.isViewWindow) return;

    // Listen for fullscreen changes from the window manager (e.g., user presses F11 in OS)
    appWindowListener?.onFullscreenChanged = (isFullscreen) {
      if (!mounted) return;
      // ערך זהה אינו נכתב שוב, כך שאין לולאה מול toggleFullscreen.
      context.read<WindowFullscreenCubit>().set(isFullscreen);
    };

    // שחזור פוקוס לאחר אירועי מצב חלון דיסקרטיים (maximize/unmaximize/fullscreen/restore)
    appWindowListener?.onWindowStateChanged = () {
      if (!mounted) return;
      FocusRepository.of(context).scheduleRestore();
    };

    // ה-WebView של תוסף אינו חלק מעץ הפוקוס של Flutter, ולכן השחזור שמעל
    // אינו מחזיר לו את המקלדת — ובחזרה ממיזעור אין אף מסלול אחר שיעשה זאת.
    // בפריים הבא, אחרי ש-FocusManager החזיר את הפוקוס שהושעה, כדי ששדה טקסט
    // שחזר לעצמו יחסום את ההעברה.
    appWindowListener?.onWindowRestoredFromMinimize = () {
      if (!mounted) return;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final activePane = context.read<TabsBloc>().state.activePane;
        if (activePane is! ToolTab || !activePane.isPlugin) return;
        unawaited(
          PluginRuntimeDispatcher.instance
              .restoreKeyboardFocusAfterWindowRestore(
                activePane.toolId,
                instanceId: activePane.instanceId,
              ),
        );
      });
    };

    // שחזור פוקוס בזמן resize רציף — עם debounce כדי למנוע הצפת קריאות
    appWindowListener?.onWindowResizeOccurred = () {
      if (!mounted) return;
      FocusRepository.of(context).scheduleRestoreDebounced();
    };
  }

  void _checkAndStartIndexing(
    BuildContext context,
    library_model.Library library,
  ) {
    // Only check once. מופעל מ-listener טעינת הספרייה כך שהוא צורך את ה-library
    // שכבר נבנה (ולא מפעיל בנייה עצמאית נוספת שתתחרה בטעינת הספר הפעיל).
    if (_hasCheckedAutoIndex) return;
    _hasCheckedAutoIndex = true;

    unawaited(_runStartupSequence(library));
  }

  /// מציג דיאלוג אישור לפני הורדה מלאה (~ג'יגות). המשתמש יכול לבחור להישאר
  /// עם הגרסה הנוכחית — אסור להוריד ספרייה מלאה ללא אישור מפורש.
  Future<void> _promptFullDownload(
    BuildContext context,
    LibraryUpdateState state,
  ) async {
    if (_isShowingFullDownloadDialog) return;
    _isShowingFullDownloadDialog = true;
    final bloc = context.read<LibraryUpdateBloc>();
    final sizeMb = ((state.plan?.totalDownloadSize ?? 0) / (1 << 20)).round();
    final sizeText = sizeMb >= 1024
        ? '${(sizeMb / 1024).toStringAsFixed(1)} GB'
        : '$sizeMb MB';
    final corrupt = DbReadWorker.corruptDatabaseDetected.value;
    try {
      final confirmed = await showTwoActionsDialog(
        context: context,
        title: corrupt
            ? LibraryMessages.libraryDbCorruptTitle
            : 'נדרשת הורדה מלאה של הספרייה',
        content: corrupt
            ? LibraryMessages.libraryDbCorruptRedownload(sizeText)
            : 'לא נמצא מסלול עדכון מצומצם למצב הנוכחי. כדי לעדכן יש להוריד '
                  'את הספרייה המלאה (כ-$sizeText). אפשר גם להמשיך עם הגרסה '
                  'הנוכחית ללא עדכון.',
        cancelText: 'המשך עם הנוכחי',
        confirmText: corrupt ? 'הורד את הספרייה מחדש' : 'הורד עדכון מלא',
      );
      if (!context.mounted) return;
      bloc.add(
        confirmed == true
            ? const ConfirmFullDownload()
            : const DeclineFullDownload(),
      );
    } finally {
      _isShowingFullDownloadDialog = false;
    }
  }

  /// מסד פגום מציג ספרים ריקים בלי שגיאה, ולכן מציעים להוריד אותו מחדש.
  Future<void> _onCorruptLibraryDb() async {
    if (!mounted || !DbReadWorker.corruptDatabaseDetected.value) return;
    final bloc = context.read<LibraryUpdateBloc>();
    if (bloc.isOfflineMode() || !bloc.areUpdatesEnabled()) {
      UiSnack.showError(
        LibraryMessages.libraryDbCorruptReinstall,
        duration: const Duration(seconds: 15),
      );
      return;
    }
    if (bloc.state.isBusy) {
      await bloc.stream.firstWhere((s) => !s.isBusy, orElse: () => bloc.state);
    }
    // עדכון שרץ בינתיים ניקה את הסימון, או שהמשתמש כבר מתבקש לבחור.
    if (!mounted ||
        !DbReadWorker.corruptDatabaseDetected.value ||
        bloc.state.status == LibraryUpdateStatus.needsFullConfirmation ||
        bloc.state.status == LibraryUpdateStatus.needsRouteChoice) {
      return;
    }
    // כל עוד המסד מסומן כפגום, הבדיקה מחזירה הורדה מלאה.
    bloc.add(const StartLibraryUpdate());
  }

  void _corruptLibraryDbChanged() => unawaited(_onCorruptLibraryDb());

  Future<void> _resolveStartupIndexing(
    BuildContext context,
    library_model.Library library,
  ) async {
    // ⚠️ החלטה פר-תהליך: הענף `autoReindexThenStart` מוחק את האינדקס שכל
    // החלונות חולקים. החלון המשני רק מדווח על מצב האינדקס ופותח את השער.
    if (!_duties.isProcessOwner) {
      _startupWorkGate.markIndexingDecisionResolved(expectIndexing: false);
      _tryStartDeferredStartupWork();
      context.read<IndexingBloc>().add(CheckIndexStatus(library));
      return;
    }

    final autoUpdateIndex = context
        .read<SettingsBloc>()
        .state
        .indexUpdateMode
        .isAutomatic;

    final requiresManualReindex = await _indexingRepository
        .requiresManualReindex(library);
    // בדיקה זולה שמונעת ריצת אינדוקס מלאה בכל עלייה כשאין עבודה אמיתית.
    final hasUnindexedBooks =
        !requiresManualReindex &&
        await _indexingRepository.hasUnindexedBooks(library);
    if (!mounted || !context.mounted) {
      return;
    }

    final pendingReconciliation = _pendingHiddenReconciliation(
      library,
      onSettled: _onStartupIndexingSettled,
    );
    final decision = decideStartupIndexing(
      requiresManualReindex: requiresManualReindex,
      autoUpdateIndex: autoUpdateIndex,
      hasUnindexedBooks: hasUnindexedBooks,
      hasPendingHiddenReconciliation: pendingReconciliation != null,
    );

    switch (decision) {
      case StartupIndexingDecision.reconcileHiddenIndex:
        _startupWorkGate.markIndexingDecisionResolved(expectIndexing: true);
        _tryStartDeferredStartupWork();
        context.read<IndexingBloc>().add(pendingReconciliation!);
        return;
      case StartupIndexingDecision.autoReindexThenStart:
        if (!await _indexingRepository.clearIndex()) {
          _startupWorkGate.markIndexingDecisionResolved(expectIndexing: false);
          _tryStartDeferredStartupWork();
          return;
        }
        if (!mounted || !context.mounted) {
          return;
        }
        _startupWorkGate.markIndexingDecisionResolved(expectIndexing: true);
        _tryStartDeferredStartupWork();
        context.read<IndexingBloc>().add(
          pendingReconciliation ??
              StartIndexing(library, onSettled: _onStartupIndexingSettled),
        );
        return;
      case StartupIndexingDecision.promptManualReindex:
        final started = await _showStartupManualReindexDialog(context, library);
        if (!started) {
          _startupWorkGate.markIndexingDecisionResolved(expectIndexing: false);
        }
        _tryStartDeferredStartupWork();
        return;
      case StartupIndexingDecision.startIndexing:
        _startupWorkGate.markIndexingDecisionResolved(expectIndexing: true);
        _tryStartDeferredStartupWork();
        context.read<IndexingBloc>().add(
          StartIndexing(library, onSettled: _onStartupIndexingSettled),
        );
        return;
      case StartupIndexingDecision.checkIndexStatus:
        _startupWorkGate.markIndexingDecisionResolved(expectIndexing: false);
        _tryStartDeferredStartupWork();
        context.read<IndexingBloc>().add(CheckIndexStatus(library));
        return;
    }
  }

  ReconcileHiddenIndex? _pendingHiddenReconciliation(
    library_model.Library library, {
    void Function()? onSettled,
  }) {
    const store = HiddenLibraryStore();
    final restore = store.hasPendingIndexReconciliation;
    final visibility = store.hasPendingVisibilityIndex;
    if (!restore && !visibility) return null;
    return ReconcileHiddenIndex(
      library,
      onSettled: onSettled,
      indexVisible: true,
      clearRestoreMarker: restore,
      clearVisibilityMarker: visibility,
      visibilityRevision: visibility ? store.visibilityRevision : null,
    );
  }

  void _onStartupIndexingSettled() {
    _startupWorkGate.markStartupIndexingSettled();
    _tryStartDeferredStartupWork();
  }

  Future<bool> _showStartupManualReindexDialog(
    BuildContext context,
    library_model.Library library,
  ) async {
    if (_isShowingStartupManualReindexDialog) {
      return false;
    }

    _isShowingStartupManualReindexDialog = true;
    final indexingBloc = context.read<IndexingBloc>();
    try {
      final result = await showTwoActionsDialog(
        context: context,
        title: 'נדרש איפוס אינדקס',
        content: 'האינדקס הקיים אינו מעודכן ביחס לשינויים האחרונים בחיפוש. עד שתבצע איפוס ואינדוקס מחדש, ייתכן שחלק מיכולות החיפוש לא יעבדו כראוי.',
        cancelText: 'אחר כך',
        confirmText: 'אפס ועדכן',
      );
      if (!mounted || !context.mounted || result != true) {
        return false;
      }

      if (!await _indexingRepository.clearIndex()) {
        return false;
      }
      if (!mounted || !context.mounted) {
        return false;
      }

      _startupWorkGate.markIndexingDecisionResolved(expectIndexing: true);
      indexingBloc.add(
        _pendingHiddenReconciliation(
              library,
              onSettled: _onStartupIndexingSettled,
            ) ??
            StartIndexing(library, onSettled: _onStartupIndexingSettled),
      );
      return true;
    } finally {
      _isShowingStartupManualReindexDialog = false;
    }
  }

  Future<void> _initializeExternalActivationMonitoring() async {
    if (!mounted) return;
    final service = _externalActivationService = context
        .read<ExternalActivationService>();
    service.attachWindow(
      _handleExternalActivationUriString,
      isVisible: AppWindowScope.controllerOf(context).isVisible,
    );
    await service.start();
  }

  Future<bool> _handleExternalActivationUriString(
    String uriString, {
    bool fromSourceWindow = false,
  }) async {
    if (!mounted) {
      return false;
    }

    try {
      final uri = Uri.tryParse(uriString);
      if (uri == null) return false;

      final action = ExternalUriRouter.parseUri(uri);
      if (action == null) {
        // מי שמסר את התוסף (המעדכן הלא-מקוון) ממתין לתוצאה גם כשהנתיב נדחה.
        final rejected = ExternalUriRouter.rejectedLocalInstall(uri);
        if (rejected != null) {
          await PluginInstallResultsLog.instance.append(
            path: rejected.path,
            outcome: PluginInstallOutcome.failed,
            message: rejected.reason,
          );
        }
        final rejectedMirror = ExternalUriRouter.rejectedMirrorUpdate(uri);
        if (rejectedMirror != null) {
          await LibraryMirrorUpdateResultsLog.instance.append(
            requestId: rejectedMirror.requestId,
            outcome: LibraryMirrorUpdateOutcome.rejected,
            message: rejectedMirror.reason,
          );
        }
        return false;
      }

      // פריט ישן ב-Jump List שאין לו כרטיסיה תואמת לא מקפיץ את החלון לחינם.
      if (action case SwitchToTabAction(:final index, :final key)
          when resolveSwitchToTabIndex(
                context.read<TabsBloc>().state.tabs,
                index: index,
                key: key,
              ) ==
              null) {
        return false;
      }

      // קישור פנימי לכרטיס כבר התקבל בחלון שבו נלחץ.
      final isLocalCard =
          fromSourceWindow &&
          action is OpenSettingsTabAction &&
          action.cardId != null;
      if (!isLocalCard &&
          externalActionRaisesWindow(
            action,
            canOpenWindows: RunnerWindowChannel.canOpenWindows,
          )) {
        await _bringWindowToFront();
      }
      if (!mounted) return false;
      return await _dispatchExternalUriAction(action);
    } catch (e, stackTrace) {
      debugPrint(
        'Failed to process external activation "$uriString": $e\n$stackTrace',
      );
      return false;
    }
  }

  /// מטפל בקישור otzaria:// שהגיע ממקור פנימי (למשל שדה חיפוש בספרייה).
  /// ניתן לקרוא לפונקציה זו דרך [MainWindowScreenKeyX.mainWindowScreen]. מחזיר `true` אם הקישור
  /// טופל בהצלחה — שדה החיפוש בספרייה משתמש בערך הזה כדי להחליט אם לנקות.
  Future<bool> handleInternalDeepLink(String uriString) =>
      _handleExternalActivationUriString(uriString, fromSourceWindow: true);

  Future<void> _bringWindowToFront() async {
    if (kIsWeb) return;
    if (!Platform.isWindows && !Platform.isLinux && !Platform.isMacOS) return;
    if (!mounted) return;
    // `raiseSelf` מעלה את חלון ה-runner, כלומר את הראשי ולא חלון Dart.
    if (!_role.isViewWindow) {
      await const RunnerWindowChannel().raiseSelf();
      return;
    }
    final window = AppWindowScope.controllerOf(context);
    await window.show();
    await window.focus();
  }

  Future<void> _showPluginInstallDialog(PluginSystemState state) async {
    if (!mounted) return;
    final bloc = context.read<PluginSystemBloc>();
    final isOfflineMode = context.read<SettingsBloc>().state.isOfflineMode;
    if (state is PluginSystemInstallRequiresPermissions) {
      final decision = resolvePluginInstallPrompt(
        state,
        isOfflineMode: isOfflineMode,
      );
      // עדכון שאין בו מה להחליט מאושר בלי דיאלוג — המשתמש הוא שביקש אותו,
      // וההרשאות שהעניק נשלחות כפי שהן. הודעת הסיום מגיעה מה-bloc.
      if (!decision.requiresUserDecision) {
        bloc.add(
          ConfirmPluginInstall(
            state.tempDirPath,
            state.manifest,
            Map.unmodifiable(decision.permissionToggles),
            reportContext: state.reportContext,
            previousVersion: state.previousVersion,
          ),
        );
        return;
      }
      final handled = await showDialogUntilTornDown<bool>(
        context: context,
        builder: (_) => BlocProvider.value(
          value: bloc,
          child: PluginInstallScreen(
            manifest: state.manifest,
            tempDirPath: state.tempDirPath,
            previousVersion: state.previousVersion,
            previousGrantedPermissions: state.previousGrantedPermissions,
            requireNewInstallation: state.requireNewInstallation,
            reportContext: state.reportContext,
            isOfflineMode: isOfflineMode,
          ),
        ),
      );
      // סגירה דרך ה-barrier (בלי כפתור) = ביטול: ניקוי תיקיית ה-temp
      // של ההתקנה ודיווח לחנות, כמו לחיצה על "ביטול".
      if (handled != true) {
        bloc.add(
          CancelPluginInstall(
            state.tempDirPath,
            reportContext: state.reportContext,
          ),
        );
      }
    } else if (state is PluginSystemDevInstallRequiresPermissions) {
      final handled = await showDialogUntilTornDown<bool>(
        context: context,
        builder: (_) => PluginInstallScreen(
          manifest: state.manifest,
          tempDirPath: '',
          previousVersion: state.previousVersion,
          isOfflineMode: isOfflineMode,
          onConfirm: (perms) => bloc.add(
            ConfirmDevPluginInstall(
              manifest: state.manifest,
              sourcePath: state.sourcePath,
              sourceType: state.sourceType,
              grantedPermissions: perms,
              previousVersion: state.previousVersion,
            ),
          ),
          onCancel: () => bloc.add(LoadPlugins()),
        ),
      );
      if (handled != true) {
        bloc.add(LoadPlugins());
      }
    } else if (state is PluginSystemOverwriteRequired) {
      final value = await showWarningDialog(
        context: context,
        title: 'התוסף כבר קיים',
        content:
            'התוסף "${state.pluginName}" בגרסה ${state.version} כבר מותקן.',
        subtitle: 'האם ברצונך להתקין מחדש ולדרוס אותו?',
        cancelText: 'ביטול',
        confirmText: 'התקן מחדש',
      );
      if (value == true) {
        bloc.add(
          InstallPluginRequested(
            state.archivePath,
            forceOverwrite: true,
            isUserInitiated: state.isUserInitiated,
          ),
        );
      } else {
        bloc.add(PluginOverwriteDeclined(state.archivePath));
      }
    } else if (state is PluginSystemDuplicateNameDetected) {
      final versions = state.duplicates.map((p) => p.version).join(', ');
      final value = await showWarningDialog(
        context: context,
        title: 'נמצא תוסף ישן באותו שם',
        content: state.duplicates.length == 1
            ? 'מותקן אצלך תוסף נוסף בשם "${state.pluginName}" (גרסה $versions) '
                  'שאינו קשור לגרסה ${state.installedVersion} שהותקנה כעת.'
            : 'מותקנים אצלך ${state.duplicates.length} תוספים נוספים בשם '
                  '"${state.pluginName}" (גרסאות $versions) שאינם קשורים '
                  'לגרסה ${state.installedVersion} שהותקנה כעת.',
        subtitle: 'האם להסיר את הישן? כך יישאר תוסף אחד בלבד בשם זה.',
        cancelText: 'השאר',
        confirmText: 'הסר את הישן',
      );
      if (value == true) {
        for (final p in state.duplicates) {
          bloc.add(UninstallPluginRequested(p.pluginId));
        }
      } else {
        bloc.add(LoadPlugins());
      }
    }
  }

  /// מחזיר `true` כאשר הפעולה בוצעה במלואה (לדוגמה: ספר אומת ונפתח). חשוב
  /// במיוחד עבור book/pdf — אם ה-id לא קיים בספרייה, מחזיר `false` כדי ששדה
  /// החיפוש בספרייה לא ינקה את הקישור שהמשתמש הדביק.
  Future<bool> _dispatchExternalUriAction(ExternalUriAction action) async {
    switch (action) {
      case OpenScreenAction(:final screen):
        context.read<NavigationBloc>().add(NavigateToScreen(screen));
        return true;
      case OpenToolAction(:final toolId, :final query):
        openToolTabById(context, toolId, query: query);
        return true;
      case OpenPluginAction(:final pluginId):
        openToolTabById(context, pluginId);
        return true;
      case OpenToolsLauncherAction():
        ToolsLauncherController.instance.open();
        return true;
      case SwitchToTabAction(:final index, :final key):
        final tabsBloc = context.read<TabsBloc>();
        final target = resolveSwitchToTabIndex(
          tabsBloc.state.tabs,
          index: index,
          key: key,
        );
        if (target == null) return false;
        tabsBloc.add(SetCurrentTab(target, targetTabId: key));
        context.read<NavigationBloc>().add(
          const NavigateToScreen(Screen.reading),
        );
        return true;
      case OpenBookAction():
        return await _openBookByExternalId(action);
      case OpenPdfBookAction():
        return await _openPdfBookByExternalId(action);
      case InstallPluginAction(:final request):
        if (!await verifySaferModePassword(context)) {
          final report = request.reportContext;
          if (report != null) {
            unawaited(
              PluginInstallReportService.report(
                report,
                success: false,
                errorMessage: 'ההתקנה נחסמה במצב סייפר',
              ),
            );
          }
          return false;
        }
        if (!mounted) return false;
        context.read<PluginSystemBloc>().add(
          InstallRemotePluginRequested(
            request.downloadUri.toString(),
            forceOverwrite: request.forceOverwrite,
            reportContext: request.reportContext,
          ),
        );
        return true;
      case InstallLocalPluginAction(:final archivePath):
        if (!await verifySaferModePassword(context)) {
          // מי שמסר את הקובץ (המעדכן הלא-מקוון) ממתין לתוצאה.
          await PluginInstallResultsLog.instance.append(
            path: archivePath,
            outcome: PluginInstallOutcome.cancelled,
            message: 'ההתקנה נחסמה במצב סייפר',
          );
          return false;
        }
        if (!mounted) return false;
        context.read<PluginSystemBloc>().add(
          InstallPluginRequested(archivePath, recordsResult: true),
        );
        return true;
      case RunSearchAction(:final query, smart: true):
        _runExternalSemanticSearch(query);
        return true;
      case RunSearchAction(:final query, :final mode):
        _runExternalSearch(query, mode: mode);
        return true;
      case RunDetectionAction(:final query):
        runDetectionDeepLink(
          query,
          controller: context.read<FocusRepository>().findRefSearchController,
          bloc: context.read<FindRefBloc>(),
          openDialog: ({required closeIfOpen}) =>
              _handleFindRefOpen(context, closeIfOpen: closeIfOpen),
        );
        return true;
      case OpenInspectionAction():
        context.read<NavigationBloc>().add(
          const NavigateToScreen(Screen.reading),
        );
        return true;
      case OpenSdkAction():
        // ניהול התוספים עבר להגדרות ← כלים; המשגר משמש רק לפתיחה.
        context.read<NavigationBloc>().add(
          const NavigateToScreen(Screen.settings),
        );
        _settingsScreenController.openTab(SettingsTab.tools);
        return true;
      case OpenNewWindowAction():
        return WindowOpener.current.openEmptyWindow();
      case ReindexLibraryAction():
        // רענון הקטלוג מהדיסק; ה-listener על completedRefreshRequestIds מריץ
        // ריצת אינדוקס עם בדיקה מלאה כשהרענון שקלט את הבקשה מסתיים.
        // מתעלם מהגדרת עדכון האינדקס האוטומטי — זו בקשה מפורשת של המשתמש.
        final requestId = _nextIndexRequestId++;
        _pendingIndexRequests[requestId] = (
          reconcile: true,
          respectAutoUpdateSetting: false,
        );
        context.read<LibraryBloc>().add(
          RefreshLibrary(requestIds: {requestId}),
        );
        return true;
      case UpdateLibraryFromMirrorAction():
        return LibraryMirrorUpdateCoordinator(
          bloc: context.read<LibraryUpdateBloc>(),
          confirm: _confirmLibraryMirrorUpdate,
          whenLibraryReady: _whenLibraryReadyForUpdate,
          showError: UiSnack.showError,
        ).handle(action);
      case OpenDailyPageAction():
        await _calendarCubit.initialized;
        if (!mounted) return false;
        final Daf daf = getDafYomi(_calendarCubit.state.todayGregorianDate);
        openDafYomiBook(
          context,
          daf.getMasechta(),
          ' ${formatAmud(daf.getDaf())}.',
        );
        return true;
      case OpenHistoryAction():
        if (!_toggleFlyout(TitleBarFlyoutKind.history)) {
          showDialogUntilTornDown(
            context: context,
            builder: (_) => const HistoryDialog(),
          );
        }
        return true;
      case OpenBookmarksAction():
        if (!_toggleFlyout(TitleBarFlyoutKind.bookmarks)) {
          showDialogUntilTornDown(
            context: context,
            builder: (_) => const BookmarksDialog(),
          );
        }
        return true;
      case ShowInfoAction():
        return await _showInfoReport(action);
      case OpenAppReportAction():
        _showAppReport();
        return true;
      case OpenReportsManagementAction():
        _showReportsManagement();
        return true;
      case OpenDonationAction():
        _showDonation();
        return true;
      case OpenSettingsTabAction(:final tab, :final cardId):
        context.read<NavigationBloc>().add(
          const NavigateToScreen(Screen.settings),
        );
        if (tab != null) {
          // הבקר שייך לחלון המקור ושומר את היעד גם לפני שמסך ההגדרות נבנה.
          _settingsScreenController.openTab(tab, cardId: cardId);
        }
        return true;
    }
  }

  /// אוסף את דוח המידע ומציג אותו בפופאפ. אינו מנווט לשום מקום — קישור `info`
  /// הוא שאילתה, לא יעד.
  ///
  /// הדיאלוג נדחה לפוסט-פריים ואינו מומתן: המתנה לסגירתו הייתה חוסמת את
  /// `ExternalActivationService.processPending` (מתנקז רק באירוע קובץ), וכן
  /// גורמת ל-`Navigator.pop` של הקורא — דיאלוג איתור מקורות — לסגור את
  /// הפופאפ הזה במקום את עצמו.
  Future<bool> _showInfoReport(ShowInfoAction action) async {
    if (_isShowingInfoReport) return true;
    _isShowingInfoReport = true;

    final pluginState = context.read<PluginSystemBloc>().state;
    final report = await AppInfoService.collect(
      action.topic,
      // מצב שאינו Loaded אינו "אין תוספים" — קוראים מהמרשם, אותו מקור שה-CLI
      // משתמש בו, כדי ששני הערוצים לא ידווחו מספרים שונים.
      pluginsLoader: () async => pluginState is PluginSystemLoaded
          ? pluginState.plugins
          : await PluginRegistryRepository().getAllPlugins(),
      errorLimit: action.errorLimit,
      fileLimit: action.fileLimit,
    );
    if (!mounted) {
      _isShowingInfoReport = false;
      return false;
    }

    WidgetsBinding.instance.addPostFrameCallback((_) async {
      try {
        if (mounted) await showAppInfoDialog(context, report);
      } finally {
        _isShowingInfoReport = false;
      }
    });
    WidgetsBinding.instance.ensureVisualUpdate();
    return true;
  }

  /// נדחה לפוסט-פריים מאותה סיבה כמו [_showInfoReport], וטופס אחד בכל פעם.
  void _showAppReport() {
    if (_isShowingAppReport) return;
    _isShowingAppReport = true;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      try {
        if (mounted) await showAppReportDialog(context);
      } finally {
        _isShowingAppReport = false;
      }
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _showReportsManagement() {
    if (_isShowingReportsManagement) return;
    _isShowingReportsManagement = true;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      try {
        if (mounted) await showReportsManagementDialog(context);
      } finally {
        _isShowingReportsManagement = false;
      }
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _showDonation() {
    if (_isShowingDonation) return;
    _isShowingDonation = true;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      try {
        if (mounted) await showOfflineDonationDialog(context);
      } finally {
        _isShowingDonation = false;
      }
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _runExternalSearch(String query, {SearchMode? mode}) {
    // ה-configuration מועברת בבנייה ולא ב-event — מניעת race עם
    // ה-UpdateSearchQuery ש-TantivyFullTextSearch שולח ב-initState.
    final tab = SearchingTab.newSearch(
      SearchingTab.titleForQuery(query),
      query,
      mode: mode,
    );
    context.read<HistoryBloc>().add(AddHistory(tab));
    context.read<TabsBloc>().add(AddTab(tab));
    context.read<NavigationBloc>().add(const NavigateToScreen(Screen.search));
    // ה-UpdateSearchQuery נשלח אוטומטית מ-TantivyFullTextSearch.initState
    // ברגע שהלשונית מוצגת לראשונה. ראה tantivy_full_text_search.dart:130-134.
  }

  /// הכרטיסייה עצמה מציגה הסכמה או הורדה חסרות, כמו חיפוש חכם מהדיאלוג.
  void _runExternalSemanticSearch(String query) {
    final tab = SemanticSearchTab(
      runOnFirstShow: true,
      options: SemanticQueryOptions(query: query),
    );
    context.read<TabsBloc>().add(AddTab(tab));
    context.read<NavigationBloc>().add(const NavigateToScreen(Screen.search));
  }

  Future<bool> _openBookByExternalId(OpenBookAction action) async {
    final library = await DataRepository.instance.library;
    if (!mounted) return false;
    final book = resolveExternalBookLink(
      library.getAllBooks(),
      action.bookId,
      source: action.source,
      isPdf: false,
    );
    if (book == null) {
      UiSnack.showError(LibraryMessages.bookNotFoundById(action.bookId));
      return false;
    }
    dispatchOpenBookAction(
      action: action,
      book: book,
      coordinator: bookOpenCoordinatorOf(context),
    );
    return true;
  }

  Future<bool> _openPdfBookByExternalId(OpenPdfBookAction action) async {
    final library = await DataRepository.instance.library;
    if (!mounted) return false;
    final book = resolveExternalBookLink(
      library.getAllBooks(),
      action.bookId,
      source: action.source,
      isPdf: true,
    );
    if (book == null) {
      UiSnack.showError(LibraryMessages.pdfBookNotFoundById(action.bookId));
      return false;
    }
    dispatchOpenPdfBookAction(
      action: action,
      book: book,
      coordinator: bookOpenCoordinatorOf(context),
    );
    return true;
  }

  @override
  void dispose() {
    _chromeAutoHide.dispose();
    _startupWorkGate.markStartupIndexingSettled();
    _startupRefreshWait.cancel();
    _indexingDeferral.clear();
    PluginPageLauncher.instance.unregister(_windowKeys, _openPluginPage);
    PluginPageLauncher.instance.unregisterInstanceOpener(
      _windowKeys,
      _openPluginInstance,
    );
    TitleBarFlyoutController.instance.unregister(_windowKeys, _toggleFlyout);
    EscapeLayers.remove(_handleFlyoutEscape);
    ToolsLauncherController.instance.unregister(
      _windowKeys,
      _openToolsLauncher,
    );
    if (!_role.isViewWindow) {
      // Clean up fullscreen callback
      appWindowListener?.onFullscreenChanged = null;
      appWindowListener?.onWindowStateChanged = null;
      appWindowListener?.onWindowRestoredFromMinimize = null;
      appWindowListener?.onWindowResizeOccurred = null;
    }
    _splashFailsafeTimer?.cancel();
    _splashReadinessSubscription?.cancel();
    _pluginInstallDialogQueue.clear();
    _externalActivationService
      ?..detachWindow(_handleExternalActivationUriString)
      ..detachViewWindow(_windowKeys.id, _handleExternalActivationUriString);
    WindowsJumpListService.instance.removeWindowTabs(_windowKeys.id);
    _calendarCubit.close();
    _removeTourOverlay();
    if (LibraryChangesNotes.instance.beforeAutoShow == _tourFinished) {
      LibraryChangesNotes.instance.beforeAutoShow = null;
    }
    DbReadWorker.corruptDatabaseDetected.removeListener(
      _corruptLibraryDbChanged,
    );
    _tourCubit.close();
    _readerLocationTracker?.dispose();
    _semanticWorkStatusSub?.cancel();
    _externalLinkWorkStatus?.dispose();
    pageController.dispose();
    super.dispose();
  }

  /// [wide] — חלון שאינו צר (WindowClass): עמודת ניווט בצד ומסכים בציר
  /// אנכי; צר — סרגל תחתון וציר אופקי.
  void _handleNavAxisChange(BuildContext context, bool wide) {
    if (_previousWideLayout == wide) return;

    final isFirstDetection = _previousWideLayout == null;
    _previousWideLayout = wide;
    if (isFirstDetection) return;

    // החלפת ציר ב-PageView (vertical↔horizontal) משבשת את חישוב העמוד
    // הפנימי של PageController: ה-pixel offset נשמר אבל ה-viewport
    // dimension משתנה (height→width), ולכן הנוסחה offset/viewport
    // מקפיצה את העמוד הפעיל. התוצאה: עמוד 1 (מסך עיון) מוצג רגעית מעל
    // המסך הנוכחי, ושאר המסכים נכפים ל-dispose ואז init מחדש (ראה למשל
    // ShamorZachorWidget בלוגים).
    //
    // הפתרון: יוצרים PageController חדש *סינכרונית* לפני בניית ה-PageView
    // החדש (בציר החדש). ה-PageView שייבנה מיד אחרי הקריאה הזו ישתמש
    // ב-controller החדש עם initialPage תקין, בלי offset יורש מהציר הקודם.
    final currentScreen = context.read<NavigationBloc>().state.currentScreen;
    final targetPage = _pageIndexForScreen(currentScreen) ?? _currentPageIndex;
    _currentPageIndex = targetPage;

    // אם מתבצע slide חוצה בזמן שינוי אוריינטציה — מבטלים אותו ונוחתים על היעד
    // האמיתי. איפוס _isCrossSliding גורם ל-slide הישן להפסיק בסיום ה-await שלו;
    // ה-setState הנדחה כופה rebuild עם הסידור הקנוני (ה-controller החדש כבר ביעד).
    if (_isCrossSliding || _transitionTargetIndex != null) {
      _transitionTargetIndex = null;
      _transitionSlotIndex = null;
      _isCrossSliding = false;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() {});
      });
    }

    final oldController = pageController;
    pageController = PageController(initialPage: targetPage);

    // dispose נדחה לפוסט-פריים: ה-PageView הישן עדיין מחובר ל-oldController
    // עד שתסתיים הרקונסיליאציה של עץ הווידג'טים בפריים הזה.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      oldController.dispose();
    });
  }

  DateTime? _lastBackPressAt;

  /// מעבר למסך אחר מציג את הסרגלים שהוסתרו בגלילה.
  void _showChromeOnNewPage(Screen screen) {
    if (screen == _chromeAutoHideScreen) return;
    _chromeAutoHideScreen = screen;
    _showHiddenChrome();
  }

  /// מעבר לכרטיסיה או לחלונית אחרת מגיע מ-listener ולא מ-build: בחירה
  /// ב-build בנתה מחדש את כל גוף המסך (כל העמודים) בכל החלפת כרטיסיה.
  void _showHiddenChrome() {
    if (_chromeAutoHide.visible) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _chromeAutoHide.show();
    });
  }

  /// מקש Back באנדרואיד: סוגר פאנל פתוח, חוזר לספרייה, ורק לחיצה
  /// כפולה בספרייה יוצאת מהאפליקציה.
  void _handleAndroidBackPress() {
    // מסך מלא נכנס מכפתור בסרגל הקורא (q12 Q8); "חזור" יוצא ממנו קודם.
    if (context.read<WindowFullscreenCubit>().state) {
      FullscreenHelper.toggleFullscreen(context, false);
      return;
    }
    if (_isToolsLauncherOpen) {
      _closeToolsLauncher();
      return;
    }
    if (_isSidePanelOpen) {
      _closeSidePanel();
      return;
    }
    if (_isReadingSettingsPanelOpen) {
      _toggleReadingSettingsPanel();
      return;
    }
    final navigationBloc = context.read<NavigationBloc>();
    if (navigationBloc.state.currentScreen != Screen.library) {
      navigationBloc.add(const NavigateToScreen(Screen.library));
      return;
    }
    final now = DateTime.now();
    if (_lastBackPressAt != null &&
        now.difference(_lastBackPressAt!) < const Duration(seconds: 2)) {
      SystemNavigator.pop();
      return;
    }
    _lastBackPressAt = now;
    UiSnack.show(CommonMessages.pressBackAgainToExit);
  }

  void _openPluginPage(String pluginId) {
    if (!mounted) return;
    openToolTabById(context, pluginId);
  }

  /// מופע נוסף של התוסף בכרטיסיה חדשה (`plugin.openSelf` עם `newTab`),
  /// עם [title] אופציונלי ככותרת הכרטיסיה.
  String? _openPluginInstance(String pluginId, [String? title]) {
    if (!mounted) return null;
    return openPluginToolInstanceById(context, pluginId, title: title);
  }

  bool _hasOpenPluginTab(String pluginId) =>
      mounted && context.read<TabsBloc>().hasOpenOrPendingToolTab(pluginId);

  void _openToolsLauncher() {
    _closeFloatingFlyout();
    if (!mounted) return;
    if (_isToolsLauncherOpen &&
        _launcherSection == ToolsLauncherSection.tools) {
      return;
    }
    _closeSidePanel();
    setState(() {
      _launcherSection = ToolsLauncherSection.tools;
      _isToolsLauncherOpen = true;
    });
  }

  /// לחיצה על "כלים" או "הרחבות": סוגרת את המשגר אם הוא כבר מציג את
  /// [section], ואחרת מציגה אותו.
  void _toggleToolsLauncher(ToolsLauncherSection section) {
    _closeFloatingFlyout();
    _closeSidePanel();
    setState(() {
      _isToolsLauncherOpen =
          !_isToolsLauncherOpen || _launcherSection != section;
      _launcherSection = section;
    });
  }

  void _closeToolsLauncher() {
    if (!_isToolsLauncherOpen) return;
    setState(() => _isToolsLauncherOpen = false);
  }

  void _toggleReadingSettingsPanel() {
    setState(() {
      _isReadingSettingsPanelOpen = !_isReadingSettingsPanelOpen;
    });
  }

  /// ודאו שה-PageView מסונכרן למצב הניווט הנוכחי גם אם בחרו שוב באותו יעד.
  Future<void> _syncPageWithState() async {
    if (!mounted || !pageController.hasClients) return;
    // לא לגעת ב-controller בזמן slide חוצה פעיל — הוא יסתיים על היעד הנכון.
    if (_isCrossSliding) return;
    final currentScreen = context.read<NavigationBloc>().state.currentScreen;
    final targetPage = _pageIndexForScreen(currentScreen);
    if (targetPage == null ||
        !shouldResyncMainPage(
          targetPage: targetPage,
          cachedPage: _currentPageIndex,
          shownPage: pageController.page,
        )) {
      return;
    }

    setState(() {
      _currentPageIndex = targetPage;
    });
    pageController.jumpToPage(targetPage);
  }

  List<NavigationDestination> _buildBarDestinations(
    List<_PinnedToolNavItem> pinnedItems, {
    required bool hideTools,
  }) {
    NavigationDestination buildNavDataDestination(int i) {
      final item = _navData[i];
      final shortcutKey = item.shortcutKey;
      final shortcut = shortcutKey == null
          ? ''
          : ShortcutValidator.getShortcutValue(shortcutKey) ?? '';
      final icon = _navigationIcon(item.icon);
      return NavigationDestination(
        tooltip: '',
        // פעולה שהמשתמש ביטל את הקיצור שלה — בלי tooltip ריק.
        icon: shortcut.isEmpty
            ? icon
            : Tooltip(
                preferBelow: false,
                message: ShortcutHelper.formatShortcutForDisplay(shortcut),
                child: icon,
              ),
        selectedIcon: _navigationIcon(item.iconFilled),
        label: context.settingsText(item.label),
      );
    }

    NavigationDestination buildPinnedItemDestination(_PinnedToolNavItem item) {
      return NavigationDestination(
        tooltip: '',
        icon: item.buildIcon(),
        label: item.label,
      );
    }

    return [
      for (int i = 0; i < _settingsNavIndex; i++)
        if (i != _toolsNavIndex || !hideTools) buildNavDataDestination(i),
      for (final item in pinnedItems) buildPinnedItemDestination(item),
      buildNavDataDestination(_settingsNavIndex),
    ];
  }

  Widget _navigationIcon(IconData icon) {
    return icon.fontPackage == OtzariaIcons.fontPackage
        ? Icon(icon)
        : RtlIcon(icon);
  }

  /// עמוד חי מחוץ למסך אסור שיקבל פוקוס: מעבר Tab שנחת בו גלל אליו את
  /// ה-PageView, והספרייה/ההגדרות הוצגו בתוך מסך העיון. גם סרגל הבחירה שלו
  /// מוסר (issue #7959).
  @visibleForTesting
  static List<Widget> excludeOffscreenPagesFromFocus(
    List<Widget> pages,
    int currentIndex,
  ) => [
    for (var i = 0; i < pages.length; i++)
      ExcludeFocus(
        key: pages[i].key,
        excluding: i != currentIndex,
        child: OffscreenSelectionToolbarGuard(
          offscreen: i != currentIndex,
          child: pages[i],
        ),
      ),
  ];

  /// מסתיים כשעמוד היעד כבר נוכחי — אחרי [transition] ו-frame נוסף. עד אז
  /// [excludeOffscreenPagesFromFocus] חוסם בו פוקוס, ובקשה נדחית בשקט.
  @visibleForTesting
  static Future<void> afterPageBecomesCurrent(Future<void> transition) async {
    await transition;
    await WidgetsBinding.instance.endOfFrame;
  }

  /// סדר העמודים במהלך slide חוצה: מחליף (swap) בין מסך היעד ([targetIndex])
  /// למסך שיושב בעמוד-השכן ([slotIndex]), כך שמסך היעד מוצג בשכן לצורך ההחלקה.
  ///
  /// כל העמודים נשארים בעץ, וה-State של עמוד שמחליף מקום נשמר דרך reparenting.
  ///
  /// במנוחה ([targetIndex] או [slotIndex] הם null) — מוחזר הסדר הקנוני כמות שהוא.
  @visibleForTesting
  static List<Widget> buildTransitionPages(
    List<Widget> canonical, {
    required int? targetIndex,
    required int? slotIndex,
  }) {
    if (targetIndex == null || slotIndex == null) {
      return canonical;
    }
    final pages = List<Widget>.of(canonical);
    pages[slotIndex] = canonical[targetIndex];
    pages[targetIndex] = canonical[slotIndex];
    return pages;
  }

  bool _toggleFlyout(TitleBarFlyoutKind kind) {
    if (!mounted || !_usesSidePanels) return false;
    if (_flyout == kind) {
      _closeFlyout();
      return true;
    }
    if (!_closeRootOverlayRoutes(context)) return true;
    _closeSidePanel();
    _closeToolsLauncher();
    // כמו בדיאלוגים: מיקום הקריאה הנוכחי נרשם לפני שהרשימה מוצגת.
    context.read<HistoryBloc>().add(FlushHistory());
    _locateFlyoutAnchor(kind);
    setState(() => _flyout = kind);
    TitleBarFlyoutController.instance.openKind(_windowKeys).value = kind;
    EscapeLayers.add(_handleFlyoutEscape, below: true);
    return true;
  }

  void _locateFlyoutAnchor(TitleBarFlyoutKind kind) {
    final tour = _windowKeys.tour;
    final button = switch (kind) {
      TitleBarFlyoutKind.history => tour.titleBarHistoryButton,
      TitleBarFlyoutKind.bookmarks => tour.titleBarBookmarkButton,
      TitleBarFlyoutKind.workspaces => tour.titleBarWorkspaceButton,
    }.currentContext?.findRenderObject();
    final body = _bodyStackKey.currentContext?.findRenderObject();
    if (button is! RenderBox || body is! RenderBox || !button.attached) {
      _flyoutAnchorRight = null;
      _flyoutTop = AppTokens.spaceSM;
      return;
    }
    final anchor = button.localToGlobal(
      button.size.bottomRight(Offset.zero),
      ancestor: body,
    );
    _flyoutAnchorRight = anchor.dx;
    _flyoutTop = anchor.dy + AppTokens.spaceXS;
  }

  void _closeFlyout() {
    if (_flyout == null || !mounted) return;
    setState(() => _flyout = null);
    EscapeLayers.remove(_handleFlyoutEscape);
    TitleBarFlyoutController.instance.openKind(_windowKeys).value = null;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _flyout == null) {
        context.read<FocusRepository>().scheduleRestore();
      }
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  /// חלונית צפה נסגרת כשפותחים משהו אחר; עמודה נעוצה נשארת.
  void _closeFloatingFlyout() {
    if (!_flyoutDocked) _closeFlyout();
  }

  /// דיאלוג או תפריט שמעל המסך — הלחיצות וה-Escape שלו, לא של החלונית.
  bool get _isTopRoute => ModalRoute.of(context)?.isCurrent ?? true;

  KeyEventResult _handleFlyoutEscape(KeyEvent event) {
    if (event is! KeyDownEvent ||
        event.logicalKey != LogicalKeyboardKey.escape ||
        _flyout == null ||
        _flyoutDocked ||
        !_isTopRoute) {
      return KeyEventResult.ignored;
    }
    _closeFlyout();
    return KeyEventResult.handled;
  }

  Widget _buildFlyoutContent(TitleBarFlyoutKind kind, {required bool canPin}) {
    return KeyedSubtree(
      key: _flyoutContentKey,
      child: TitleBarFlyoutContent(
        key: ValueKey(kind),
        kind: kind,
        pinned: _flyoutPinned,
        docked: _flyoutDocked,
        canPin: canPin,
        onClose: _closeFlyout,
        onTogglePin: () => setState(() => _flyoutPinned = !_flyoutPinned),
      ),
    );
  }

  Widget _buildFloatingFlyout(TitleBarFlyoutKind kind, {required bool canPin}) {
    final cs = Theme.of(context).colorScheme;
    return Positioned.fill(
      child: CustomSingleChildLayout(
        delegate: TitleBarFlyoutLayout(
          anchorRight: _flyoutAnchorRight,
          top: _flyoutTop,
        ),
        child: TapRegion(
          groupId: TitleBarFlyoutController.instance,
          onTapOutside: (_) {
            if (_isTopRoute) _closeFlyout();
          },
          child: Material(
            color: AppSurfaces.panelBackground(context),
            elevation: AppTokens.elevation2,
            shape: RoundedRectangleBorder(
              borderRadius: AppTokens.borderRadiusAll,
              side: BorderSide(color: cs.outlineVariant),
            ),
            clipBehavior: Clip.antiAlias,
            child: ChromeDirectionality(
              child: _buildFlyoutContent(kind, canPin: canPin),
            ),
          ),
        ),
      ),
    );
  }

  /// בחלון צר נשארים הדיאלוגים ומסך הספרייה: אין ליד מה להציג חלונית.
  bool get _usesSidePanels => WindowClass.usesSideNavigationOf(context);

  int? get _openSidePanelNavIndex => !_isSidePanelOpen
      ? null
      : switch (_sidePanel) {
          _SidePanel.library => 0,
          _SidePanel.find => 1,
          _SidePanel.search => 3,
          null => null,
        };

  void _openSidePanel(
    _SidePanel panel, {
    SearchingTab? existingTab,
    SearchingTab? editTab,
    SearchMode? searchMode,
  }) {
    if (!_closeRootOverlayRoutes(context)) return;
    _closeToolsLauncher();
    _closeFloatingFlyout();
    // כמו בדיאלוג האיתור: שדה החלונית לוקח את הפוקוס מהבחירה בספר (#6946).
    if (!_isSidePanelOpen) {
      _keptSelectionForPanel =
          _readingScreenKey.currentState?.rememberSelectionBeforePageHide() ??
          false;
    }
    setState(() {
      _sidePanel = panel;
      _isSidePanelOpen = true;
      _sidePanelGeneration++;
      _panelExistingTab = existingTab;
      _panelEditTab = editTab;
      _panelSearchMode = searchMode;
    });
  }

  void _closeSidePanel() {
    if (!_isSidePanelOpen || !mounted) return;
    setState(() => _isSidePanelOpen = false);
    final keptSelection = _keptSelectionForPanel;
    _keptSelectionForPanel = false;
    // אחרי ה-frame, כמו בסגירת דיאלוג: החלונית כבר ויתרה על הפוקוס.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _isSidePanelOpen) return;
      final screen = context.read<NavigationBloc>().state.currentScreen;
      final readerPage = screen == Screen.reading || screen == Screen.search;
      if (keptSelection && readerPage) {
        _readingScreenKey.currentState?.restoreSelectionAfterPageShow(
          context.read<TabsBloc>().state.activePane,
        );
      }
      context.read<FocusRepository>().scheduleRestore();
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _toggleSidePanel(_SidePanel panel) {
    if (_isSidePanelOpen && _sidePanel == panel) {
      _closeSidePanel();
    } else {
      _openSidePanel(panel);
    }
  }

  /// הספרייה כחלונית. false — יש לעבור למסך הספרייה (חלון צר, או שאין
  /// ספרייה ומסך ההגדרה הוא המקום להוסיף אותה).
  bool _toggleLibraryPanel() {
    final navigation = context.read<NavigationBloc>().state;
    if (!_usesSidePanels ||
        navigation.isLibraryEmpty ||
        navigation.currentScreen == Screen.library) {
      return false;
    }
    final library = context.read<LibraryBloc>();
    if (library.state.library == null && !library.state.isLoading) {
      library.add(LoadLibrary());
    }
    _toggleSidePanel(_SidePanel.library);
    return true;
  }

  void _requestLibrary() {
    if (_toggleLibraryPanel()) return;
    context.read<NavigationBloc>().add(const NavigateToScreen(Screen.library));
  }

  /// עריכת חיפוש קיים מתוך לשונית התוצאות.
  void openSearchEditor(SearchingTab editTab) {
    if (_usesSidePanels) {
      _openSidePanel(_SidePanel.search, editTab: editTab);
      return;
    }
    showDialogUntilTornDown<void>(
      context: context,
      builder: (_) => SearchDialog(editTab: editTab),
    );
  }

  void _openAdvancedSearch() {
    if (_usesSidePanels) {
      _openSidePanel(_SidePanel.search, searchMode: SearchMode.advanced);
      return;
    }
    showDialogUntilTornDown<void>(
      context: context,
      builder: (_) => const SearchDialog(
        existingTab: null,
        initialSearchMode: SearchMode.advanced,
      ),
    );
  }

  Widget _buildSidePanel() {
    final panel = _sidePanel;
    return ContextOverlayPanel(
      key: _sidePanelOverlayKey,
      isOpen: _isSidePanelOpen,
      onClose: _closeSidePanel,
      alignment: AlignmentDirectional.centerStart,
      // צמוד לסרגל הניווט שפתח אותו.
      sideMargin: AppTokens.spaceXS,
      width: _kSidePanelWidth,
      minWidth: 300,
      contentPadding: EdgeInsets.zero,
      backgroundColor: AppSurfaces.panelBackground(context),
      // התוכן יורד מיד בסגירה, כדי שהשדה שלו לא יתפוס שוב את הפוקוס.
      child: panel == null || !_isSidePanelOpen
          ? const SizedBox.shrink()
          : DialogPanelScope(
              key: ValueKey(_sidePanelGeneration),
              close: _closeSidePanel,
              child: switch (panel) {
                _SidePanel.library => LibraryPanel(
                  onClose: _closeSidePanel,
                  onOpenFullLibrary: () {
                    _closeSidePanel();
                    context.read<NavigationBloc>().add(
                      const NavigateToScreen(Screen.library),
                    );
                  },
                ),
                _SidePanel.find => FindRefDialog(),
                _SidePanel.search => SearchDialog(
                  existingTab: _panelExistingTab,
                  editTab: _panelEditTab,
                  initialSearchMode: _panelSearchMode,
                  onNewSearch: () => _openSidePanel(_SidePanel.search),
                ),
              },
            ),
    );
  }

  /// חלוניות הצד וחלונית הכלים, זו לצד זו באותו אזור תוכן.
  Widget _buildOverlayPanels() => Stack(
    fit: StackFit.expand,
    children: [_buildToolsLauncher(), _buildSidePanel()],
  );

  Widget _buildToolsLauncher() => ContextOverlayPanel(
    key: _toolsLauncherOverlayKey,
    isOpen: _isToolsLauncherOpen,
    onClose: _closeToolsLauncher,
    alignment: AlignmentDirectional.centerStart,
    width: _kToolsLauncherWidth,
    contentPadding: EdgeInsets.zero,
    // כמו הסימניות וההיסטוריה: גוף בהיר, והריחוף על כלי בהיר ממנו ולא כהה.
    backgroundColor: AppSurfaces.cardDialogBackground(context),
    deferChildBuildOnOpen: true,
    child: ToolsLauncherPanel(
      key: _launcherSection == ToolsLauncherSection.tools
          ? _windowKeys.tour.toolsLauncherPanel
          : const ValueKey('extensions-launcher'),
      section: _launcherSection,
      onClose: _closeToolsLauncher,
      onToolSelected: (entry) {
        _closeToolsLauncher();
        openToolTab(context, entry);
      },
    ),
  );

  /// בונה את רשימת עמודי ה-PageView לפי מצב המעבר הנוכחי (ראה
  /// [buildTransitionPages]).
  List<Widget> _buildPagesList({
    required bool showSideTabs,
    required Widget? toolsLauncher,
  }) {
    final pages = [
      _cachedLibraryPage!,
      // גם viewport זמני בגודל אפס חייב לשמר את ה-State של תוסף פתוח.
      KeepAlivePage(
        key: const ValueKey('page-reading'),
        // העמודה בתוך עמוד העיון ולפי הכרטיסיות בלבד: סביב כל ה-PageView
        // היא מצרה גם את הספרייה בזמן המעבר (issue #4173).
        child: ChromeDirectionality(
          child: ReadingTabsSidePanel(
            show: showSideTabs,
            // מוק הגרירה נמדד מכאן: אזור התוכן שליד העמודה.
            child: RepaintBoundary(
              key: _windowKeys.windowContentBoundary,
              child: Stack(
                children: [
                  _cachedReadingScreen!,
                  ?toolsLauncher,
                ],
              ),
            ),
          ),
        ),
      ),
      _cachedSettingsPage!,
    ];
    final canonical = excludeOffscreenPagesFromFocus(pages, _currentPageIndex);
    return buildTransitionPages(
      canonical,
      targetIndex: _transitionTargetIndex,
      slotIndex: _transitionSlotIndex,
    );
  }

  /// החלקה (slide) ישירה בין מסכים לא-סמוכים בלי שעמודי הביניים ייראו.
  ///
  /// הטכניקה: מציבים זמנית את מסך היעד בעמוד-השכן בכיוון התנועה ([slot]),
  /// מחליקים מרחק עמוד אחד בלבד (כך נראים רק המסך היוצא והיעד — לא הביניים),
  /// ובסיום קופצים למיקום האמיתי של היעד. ה-GlobalKey של מסך היעד גורם ל-Flutter
  /// להעביר (reparent) את ה-Element החי מ-[slot] ל-[to] בלי בנייה מחדש.
  Future<void> _slideToDistantPage(int from, int to) async {
    final slot = from + (to > from ? 1 : -1);
    setState(() {
      _isCrossSliding = true;
      _transitionTargetIndex = to;
      _transitionSlotIndex = slot;
    });

    // המתנה לסוף ה-frame כדי שהסידור הזמני (מסך היעד בעמוד-השכן) יעבור layout
    // לפני תחילת האנימציה.
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted || !pageController.hasClients || !_isCrossSliding) return;

    await AppMotion.scroll(
      context,
      AppTokens.animPanelSlide,
      animate: (duration) => pageController.animateToPage(
        slot,
        duration: duration,
        curve: Curves.easeInOut,
      ),
      jump: () => pageController.jumpToPage(slot),
    );
    if (!mounted || !pageController.hasClients || !_isCrossSliding) return;

    // סיום: שחזור הסידור הקנוני וקפיצה ליעד האמיתי — שתי הפעולות סינכרוניות
    // באותו tick, כך שה-build הבא רואה את שתיהן יחד (ללא frame ביניים מהבהב).
    setState(() {
      _currentPageIndex = to;
      _transitionTargetIndex = null;
      _transitionSlotIndex = null;
      _isCrossSliding = false;
    });
    pageController.jumpToPage(to);
  }

  void _handleNavigationChange(
    BuildContext context,
    NavigationState state,
  ) async {
    if (!mounted || !context.mounted) return;

    final shouldExitFullscreen =
        FullscreenHelper.shouldExitFullscreenOnNavigation(
          platform: defaultTargetPlatform,
          isFullscreen: context.read<WindowFullscreenCubit>().state,
          screen: state.currentScreen,
          hasOpenTabs: context.read<TabsBloc>().state.hasOpenTabs,
        );
    if (shouldExitFullscreen) {
      FullscreenHelper.toggleFullscreen(context, false);
    }

    final targetPage = _pageIndexForScreen(state.currentScreen);
    final readingPage = _pageIndexForScreen(Screen.reading);
    if (state.currentScreen != _lastScreen) {
      // גם מסלולי ניווט שאינם סרגל הניווט (קיצורי מקלדת, סימניות, קישור עמוק)
      // חייבים לסגור את הפאנל — ה-scrim שלו מכסה רק את אזור התוכן.
      _closeToolsLauncher();
      _closeSidePanel();
      if (_lastScreen == Screen.library) {
        final libraryState = _windowKeys.libraryBrowser.currentState;
        if (libraryState != null) {
          (libraryState as dynamic).closeTransientPanels();
        }
      }
      // יציאה ממסך העיון משהה את התוספים שבטאב הפעיל (חוסך CPU/RAM ברקע);
      // חזרה מחדשת אותם.
      PluginRuntimeDispatcher.instance.setReaderScreenVisible(
        state.currentScreen == Screen.reading ||
            state.currentScreen == Screen.search,
        viewId: _viewId,
      );
      // בקשת מיקוד אזור הקריאה שייכת למסך העיון בלבד; בעזיבתו היא מתבטלת כדי
      // שלא תירה מאוחר יותר, כשהתוכן נרשם, ותחטוף פוקוס משדה במסך הנוכחי.
      if (state.currentScreen != Screen.reading) {
        context.read<FocusRepository>().cancelPendingTabContentFocus();
        PluginRuntimeDispatcher.instance.cancelPendingKeyboardFocus();
      }
      if (_currentPageIndex == readingPage &&
          targetPage != null &&
          targetPage != _currentPageIndex) {
        _readingScreenKey.currentState?.rememberSelectionBeforePageHide();
        // אחרי המעבר תוכן הכרטיסייה אינו מצויר, ואין ממה לצלם תמונה ממוזערת.
        final tab = context.read<TabsBloc>().state.currentTab;
        if (tab != null) {
          unawaited(
            _windowKeys.tabThumbnails.refresh(tab).catchError((Object _) {}),
          );
        }
      }
      _lastScreen = state.currentScreen;
    }

    var pageTransition = Future<void>.value();
    if (targetPage != null && _currentPageIndex != targetPage) {
      if (_isCrossSliding) {
        // הגיע מעבר חדש באמצע slide פעיל — מסיימים אותו מיד ונוחתים על היעד
        // החדש בקפיצה. איפוס _isCrossSliding גורם ל-slide הקודם להפסיק בסיום
        // ה-await שלו (ההגנה !_isCrossSliding).
        setState(() {
          _currentPageIndex = targetPage;
          _transitionTargetIndex = null;
          _transitionSlotIndex = null;
          _isCrossSliding = false;
        });
        if (pageController.hasClients) {
          pageController.jumpToPage(targetPage);
        }
      } else if (pageController.hasClients) {
        // עמודים סמוכים — החלקה (slide) רגילה. עמודים לא-סמוכים
        // (למשל "ספריה" → "כלים") — החלקה ישירה דרך _slideToDistantPage, כך
        // שעמוד הביניים ("עיון") אינו נראה ומערכת התוספים/WebView אינה נטענת
        // לחינם. ראה [resolvePageTransition].
        final currentPage = pageController.page?.round() ?? _currentPageIndex;
        final transition = AppMotion.reduced(context)
            ? PageTransitionKind.snap
            : resolvePageTransition(
                currentPage: currentPage,
                targetPage: targetPage,
              );
        switch (transition) {
          case PageTransitionKind.snap:
            setState(() {
              _currentPageIndex = targetPage;
            });
            pageController.jumpToPage(targetPage);
          case PageTransitionKind.slide:
            setState(() {
              _currentPageIndex = targetPage;
            });
            final slide = AppMotion.scroll(
              context,
              AppTokens.animPanelSlide,
              animate: (duration) => pageController.animateToPage(
                targetPage,
                duration: duration,
                curve: Curves.easeInOut,
              ),
              jump: () => pageController.jumpToPage(targetPage),
            );
            if (targetPage == readingPage) pageTransition = slide;
          case PageTransitionKind.crossSlide:
            pageTransition = _slideToDistantPage(currentPage, targetPage);
        }
      } else {
        setState(() {
          _currentPageIndex = targetPage;
        });
      }
    }

    if (state.currentScreen == Screen.library) {
      if (shouldAutofocusLibrarySearch(defaultTargetPlatform)) {
        unawaited(
          afterPageBecomesCurrent(pageTransition).then((_) {
            if (!mounted || _lastScreen != Screen.library) return;
            this.context.read<FocusRepository>().requestLibrarySearchFocus(
              selectAll: true,
            );
          }),
        );
      }
    } else if (targetPage == readingPage) {
      final isReading = state.currentScreen == Screen.reading;
      void restoreFocus() {
        if (!mounted || _lastScreen != state.currentScreen) return;
        final pane = isReading
            ? this.context.read<TabsBloc>().state.activePane
            : null;
        final keepFocus =
            _readingScreenKey.currentState?.restoreSelectionAfterPageShow(
              pane,
            ) ??
            false;
        if (!isReading) return;
        final focus = this.context.read<FocusRepository>();
        // טאב כלי מקבל פוקוס בעצמו, כדי לא להעביר מקלדת מה-WebView לספר אחר.
        if (pane is ToolTab) {
          if (!keepFocus) focus.requestTabContentFocus(pane);
        } else {
          focus.requestBookContentFocus(requestFocus: !keepFocus);
        }
      }

      if (_readingScreenKey.currentState?.hasSelectionBeforePageHide == true) {
        unawaited(
          afterPageBecomesCurrent(pageTransition).then((_) => restoreFocus()),
        );
      } else if (isReading) {
        WidgetsBinding.instance.addPostFrameCallback((_) => restoreFocus());
      }
    } else if (state.currentScreen == Screen.settings) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          context.read<FocusRepository>().requestSettingsFocus();
        }
      });
    } else if (state.currentScreen == Screen.find) {
      // find_ref_dialog registers its own restorer on open
      context.read<FocusRepository>().requestFindRefSearchFocus();
    }
  }

  void _handleTourStepChanged(TourStep step) {
    // סגירת חלוניות איתור/חיפוש בכל מעבר שלב, למעט כאשר השלב החדש דורש פתיחה
    final shouldOpenFindRef = step.action == TourStepAction.openFindRef;
    final shouldOpenSearch = step.action == TourStepAction.openSearch;
    if (!shouldOpenFindRef && _isFindRefOpen) {
      Navigator.of(context, rootNavigator: true).maybePop();
    }
    if (!shouldOpenSearch && _isSearchOpen) {
      Navigator.of(context, rootNavigator: true).maybePop();
    }
    _closeSidePanel();
    // פאנל המשגר אינו route ולכן maybePop לא נוגע בו; בלי הסגירה המפורשת הוא
    // היה נשאר פרוש מעל שאר שלבי הסיור.
    if (step.action != TourStepAction.openTools) _closeToolsLauncher();

    switch (step.action) {
      case TourStepAction.openLibrary:
        context.read<NavigationBloc>().add(
          const NavigateToScreen(Screen.library),
        );
      case TourStepAction.openLibraryHome:
        context.read<NavigationBloc>().add(
          const NavigateToScreen(Screen.library),
        );
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          (_windowKeys.libraryBrowser.currentState as dynamic).navigateHome();
        });
      case TourStepAction.openLibraryBookPreview:
        context.read<NavigationBloc>().add(
          const NavigateToScreen(Screen.library),
        );
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          final libraryState = _windowKeys.libraryBrowser.currentState;
          if (libraryState != null) {
            (libraryState as dynamic).prepareTourBookPreview();
          }
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted) return;
            _tourOverlayEntry?.markNeedsBuild();
            _scheduleTourTargetRebuilds(remainingFrames: 6);
          });
        });
      case TourStepAction.openReading:
        context.read<NavigationBloc>().add(
          const NavigateToScreen(Screen.reading),
        );
        if (_openGenesisForTour) {
          _openGenesisForTour = false;
          _openTourGenesisInReader();
        }
        if (step.id == 'toc') {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted) return;
            final tocContext =
                _windowKeys.tour.textBookNavigation.currentContext;
            if (tocContext != null && tocContext.mounted) {
              tocContext.read<TextBookBloc>().add(const ToggleLeftPane(true));
            }
          });
        }
      case TourStepAction.openTools:
        ToolsLauncherController.instance.open();
      case TourStepAction.openSettings:
        context.read<NavigationBloc>().add(
          const NavigateToScreen(Screen.settings),
        );
      case TourStepAction.openDesignSettings:
        _settingsScreenController.openTab(SettingsTab.design);
        context.read<NavigationBloc>().add(
          const NavigateToScreen(Screen.settings),
        );
      case TourStepAction.openFindRef:
        _openGenesisForTour = true;
        _openTourFindRef();
      case TourStepAction.openSearch:
        _handleSearchTabOpen(context, closeIfOpen: false, forceDialog: true);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          _bringTourOverlayToFront();
        });
      case TourStepAction.none:
        break;
    }
    _scheduleTourOverflowMenuForStep(step);
    _scheduleTourTargetRebuilds(remainingFrames: 4);
  }

  void _scheduleTourOverlayInsert() {
    if (_tourOverlayInsertScheduled) {
      return;
    }
    _tourOverlayInsertScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _tourOverlayInsertScheduled = false;
      if (!mounted) {
        return;
      }
      _ensureTourOverlay();
    });
  }

  void _ensureTourOverlay() {
    if (_tourOverlayEntry != null) {
      return;
    }
    final overlay = Navigator.of(context, rootNavigator: true).overlay;
    if (overlay == null) {
      return;
    }
    _tourOverlayEntry = OverlayEntry(
      builder: (context) => BlocProvider.value(
        value: _tourCubit,
        child: TourOverlayScreen(
          onStepChanged: _handleTourStepChanged,
          onNext: _handleTourNext,
          targetRectResolver: _resolveTourTargetRect,
          targetRectsResolver: _resolveTourTargetRects,
        ),
      ),
    );
    overlay.insert(_tourOverlayEntry!);
  }

  void _bringTourOverlayToFront() {
    final overlay = Navigator.of(context, rootNavigator: true).overlay;
    final entry = _tourOverlayEntry;
    if (overlay == null || entry == null) {
      return;
    }
    entry.remove();
    overlay.insert(entry);
  }

  void _scheduleBringTourOverlayToFront({required int remainingFrames}) {
    if (remainingFrames <= 0) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) {
        return;
      }
      _bringTourOverlayToFront();
      _tourOverlayEntry?.markNeedsBuild();
      _scheduleBringTourOverlayToFront(remainingFrames: remainingFrames - 1);
    });
  }

  void _removeTourOverlay() {
    _tourOverlayEntry?.remove();
    _tourOverlayEntry?.dispose();
    _tourOverlayEntry = null;
  }

  void _handleTourNext(TourStep step) {
    if (step.id == 'find_ref') {
      _openFirstTourFindRefResult();
      return;
    }
    if (step.id == 'advanced_search' && _isSearchOpen) {
      Navigator.of(context, rootNavigator: true).pop();
    }
    _closeTourOverflowMenuIfNeeded();
    _tourCubit.next();
  }

  void _scheduleTourOverflowMenuForStep(TourStep step) {
    if (!_usesReadingOverflowMenu(step.area)) {
      _closeTourOverflowMenuIfNeeded();
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _directReadingTourTargetRect(step.area) != null) {
        _closeTourOverflowMenuIfNeeded();
        return;
      }
      _openReadingOverflowMenuForTour();
    });
  }

  bool _usesReadingOverflowMenu(TourSpotlightArea area) {
    return area == TourSpotlightArea.commentators ||
        area == TourSpotlightArea.bookmark ||
        area == TourSpotlightArea.bookSearch ||
        area == TourSpotlightArea.print;
  }

  void _openReadingOverflowMenuForTour() {
    final state =
        (_windowKeys.tour.textBookOverflow.currentState ??
                _windowKeys.tour.pdfBookOverflow.currentState)
            as dynamic;
    if (state == null) {
      return;
    }
    state?.showMenu();
    _tourOpenedOverflowMenu = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) {
        return;
      }
      _bringTourOverlayToFront();
      _scheduleTourTargetRebuilds(remainingFrames: 3);
    });
  }

  void _closeTourOverflowMenuIfNeeded() {
    if (!_tourOpenedOverflowMenu) {
      return;
    }
    _tourOpenedOverflowMenu = false;
    Navigator.of(context, rootNavigator: true).maybePop();
  }

  void _openTourFindRef() {
    final focusRepository = context.read<FocusRepository>();
    focusRepository.findRefSearchController.text = 'בראשית';
    focusRepository.findRefSearchController.selection =
        const TextSelection.collapsed(offset: 'בראשית'.length);
    context.read<FindRefBloc>().add(const SearchRefRequested('בראשית'));
    _handleFindRefOpen(context, closeIfOpen: false, transparentBarrier: true);
    _scheduleBringTourOverlayToFront(remainingFrames: 6);
  }

  Future<void> _openFirstTourFindRefResult() async {
    final findRefState = context.read<FindRefBloc>().state;
    if (findRefState is! FindRefSuccess || findRefState.refs.isEmpty) {
      return;
    }

    final ref = findRefState.refs.first;
    Book? book;
    try {
      final library = await DataRepository.instance.library;
      book = _findBookByTitle(library, ref.title);
    } catch (e) {
      debugPrint('Error searching library: $e');
    }

    if (!mounted) {
      return;
    }

    book ??= ref.isPdf
        ? PdfBook(title: ref.title, path: ref.filePath)
        : TextBook(title: ref.title);

    _openGenesisForTour = false;
    if (_isFindRefOpen) {
      Navigator.of(context, rootNavigator: true).pop();
    }
    // לא סוגרים טאבים פתוחים: התוצאה נפתחת בסוף רשימת הטאבים (ללא
    // insertAdjacent), כך שטאבי טקסט קיימים מעובדים לפניה ומשחררים את מפתחות
    // הסיור לפני שהיא מקבלת אותם — בלי כפילות GlobalKeys.
    final frameCompleter = Completer<void>();
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => frameCompleter.complete(),
    );
    await frameCompleter.future;
    if (!mounted) return;
    openBook(
      context,
      book,
      ref.segment.toInt(),
      '',
      ignoreHistory: true,
      requiresStableLayout: ref.isPdf,
    );
    if (_tourCubit.state.currentStep?.id == 'find_ref') {
      await _tourCubit.next();
    }
  }

  Rect? _resolveTourTargetRect(TourStep step) {
    final exactRect = _exactTourTargetRect(step);
    if (exactRect != null) {
      return exactRect;
    }
    if (_usesReadingOverflowMenu(step.area)) {
      return _readingTourTargetRect(step.area);
    }
    if (step.area != TourSpotlightArea.bookCard) {
      return null;
    }
    final libraryState = _windowKeys.libraryBrowser.currentState;
    if (libraryState == null) {
      return null;
    }
    return (libraryState as dynamic).tourBookCardRect() as Rect?;
  }

  Rect? _exactTourTargetRect(TourStep step) {
    switch (step.id) {
      case 'navigation':
        return _combinedRectForKeys(_windowKeys.tour.mainNavigation);
      case 'library':
        return _libraryTourRect('tourLibraryRect');
      case 'library_search':
        return _libraryTourRect('tourLibrarySearchRect');
      case 'categories':
        return _libraryTourRect('tourLibraryCategoriesRect');
      case 'advanced_search':
        return _rectForGlobalKey(_windowKeys.tour.searchDialog);
      case 'find_ref':
        return _rectForGlobalKey(_windowKeys.tour.findRefDialog);
      case 'reading':
        return _rectForGlobalKey(_windowKeys.tour.readingScreen);
      case 'tabs':
        return _tabsTourTargetRect();
      case 'reading_settings':
        return _rectForGlobalKey(_windowKeys.tour.readingSettingsButton);
      case 'tools':
        return _navItemTourRect(_toolsNavIndex);
      case 'settings':
        return _navItemTourRectForScreen(Screen.settings);
      case 'appearance':
        return _rectForGlobalKey(_windowKeys.tour.settingsTabs[0]!);
    }

    if (step.id == 'toc') {
      return _rectForGlobalKey(_windowKeys.tour.textBookNavigation) ??
          _rectForGlobalKey(_windowKeys.tour.pdfBookNavigation);
    }

    return switch (step.area) {
      TourSpotlightArea.tableOfContents =>
        _rectForGlobalKey(_windowKeys.tour.textBookNavigation) ??
            _rectForGlobalKey(_windowKeys.tour.pdfBookNavigation),
      // טיפים חיים באזור ההגדרות נצמדים לפריט הניווט של ההגדרות
      TourSpotlightArea.settings => _navItemTourRectForScreen(Screen.settings),
      _ => null,
    };
  }

  List<Rect> _resolveTourTargetRects(TourStep step) {
    if (step.id == 'advanced_search') {
      final dialogRect = _rectForGlobalKey(_windowKeys.tour.searchDialog);
      final navSearchRect = _navItemTourRectForScreen(Screen.search);
      return [?dialogRect, ?navSearchRect];
    }

    if (step.id == 'find_ref') {
      final dialogRect = _rectForGlobalKey(_windowKeys.tour.findRefDialog);
      final navFindRefRect = _navItemTourRectForScreen(Screen.find);
      return [?dialogRect, ?navFindRefRect];
    }

    if (step.id == 'toc') {
      final buttonRect =
          _rectForGlobalKey(_windowKeys.tour.textBookNavigation) ??
          _rectForGlobalKey(_windowKeys.tour.pdfBookNavigation);
      final panelRect = _rectForGlobalKey(
        _windowKeys.tour.activeTextBookNavPanel,
      );
      return [?buttonRect, ?panelRect];
    }

    if (step.id == 'tools') {
      final navRect = _navItemTourRect(_toolsNavIndex);
      final panelRect = _isToolsLauncherOpen
          ? _rectForGlobalKey(_windowKeys.tour.toolsLauncherPanel)
          : null;
      return [?navRect, ?panelRect];
    }

    if (step.id == 'bookmark') {
      final titleBarHistoryRect = _rectForGlobalKey(
        _windowKeys.tour.titleBarHistoryButton,
      );
      final titleBarBookmarkRect = _rectForGlobalKey(
        _windowKeys.tour.titleBarBookmarkButton,
      );
      final directRect = _directReadingTourTargetRect(step.area);
      if (directRect != null) {
        return [directRect, ?titleBarHistoryRect, ?titleBarBookmarkRect];
      }
      final overflowRect =
          _rectForGlobalKey(_windowKeys.tour.textBookOverflow) ??
          _rectForGlobalKey(_windowKeys.tour.pdfBookOverflow);
      final menuItemRect = _readingOverflowMenuItemRect(step.area);
      return [
        ?overflowRect,
        ?menuItemRect,
        ?titleBarHistoryRect,
        ?titleBarBookmarkRect,
      ];
    }

    if (!_usesReadingOverflowMenu(step.area)) {
      final rect = _resolveTourTargetRect(step);
      return rect == null ? const [] : [rect];
    }

    final directRect = _directReadingTourTargetRect(step.area);
    if (directRect != null) {
      return [directRect];
    }

    final overflowRect =
        _rectForGlobalKey(_windowKeys.tour.textBookOverflow) ??
        _rectForGlobalKey(_windowKeys.tour.pdfBookOverflow);
    final menuItemRect = _readingOverflowMenuItemRect(step.area);
    return [?overflowRect, ?menuItemRect];
  }

  Rect? _readingTourTargetRect(TourSpotlightArea area) {
    final directRect = _directReadingTourTargetRect(area);
    if (directRect != null) {
      return directRect;
    }

    final overflowRect =
        _rectForGlobalKey(_windowKeys.tour.textBookOverflow) ??
        _rectForGlobalKey(_windowKeys.tour.pdfBookOverflow);
    final menuItemRect = _readingOverflowMenuItemRect(area);

    if (overflowRect != null && menuItemRect != null) {
      return overflowRect.expandToInclude(menuItemRect);
    }
    return menuItemRect ?? overflowRect;
  }

  Rect? _directReadingTourTargetRect(TourSpotlightArea area) {
    return switch (area) {
      TourSpotlightArea.commentators => _rectForGlobalKey(
        _windowKeys.tour.textBookCommentators,
      ),
      TourSpotlightArea.bookmark =>
        _rectForGlobalKey(_windowKeys.tour.textBookBookmark) ??
            _rectForGlobalKey(_windowKeys.tour.pdfBookBookmark),
      TourSpotlightArea.bookSearch =>
        _rectForGlobalKey(_windowKeys.tour.textBookSearch) ??
            _rectForGlobalKey(_windowKeys.tour.pdfBookSearch),
      TourSpotlightArea.print =>
        _rectForGlobalKey(_windowKeys.tour.textBookPrint) ??
            _rectForGlobalKey(_windowKeys.tour.pdfBookPrint),
      _ => null,
    };
  }

  Rect? _readingOverflowMenuItemRect(TourSpotlightArea area) {
    return switch (area) {
      TourSpotlightArea.commentators => _rectForGlobalKey(
        _windowKeys.tour.textBookOverflowCommentators,
      ),
      TourSpotlightArea.bookmark =>
        _rectForGlobalKey(_windowKeys.tour.textBookOverflowBookmark) ??
            _rectForGlobalKey(_windowKeys.tour.pdfBookOverflowBookmark),
      TourSpotlightArea.bookSearch =>
        _rectForGlobalKey(_windowKeys.tour.textBookOverflowSearch) ??
            _rectForGlobalKey(_windowKeys.tour.pdfBookOverflowSearch),
      TourSpotlightArea.print =>
        _rectForGlobalKey(_windowKeys.tour.textBookOverflowPrint) ??
            _rectForGlobalKey(_windowKeys.tour.pdfBookOverflowPrint),
      _ => null,
    };
  }

  Rect? _libraryTourRect(String methodName) {
    final libraryState = _windowKeys.libraryBrowser.currentState;
    if (libraryState == null) {
      return null;
    }
    final dynamic state = libraryState;
    return switch (methodName) {
      'tourLibraryRect' => state.tourLibraryRect() as Rect?,
      'tourLibrarySearchRect' => state.tourLibrarySearchRect() as Rect?,
      'tourLibraryCategoriesRect' => state.tourLibraryCategoriesRect() as Rect?,
      _ => null,
    };
  }

  Rect? _combinedRectForKeys(Iterable<GlobalKey> keys) {
    Rect? combined;
    for (final key in keys) {
      final rect = _rectForGlobalKey(key);
      if (rect == null) continue;
      combined = combined == null ? rect : combined.expandToInclude(rect);
    }
    return combined;
  }

  Rect? _tabsTourTargetRect() {
    // במצב "בצד" העמודה האנכית היא רצועת הכרטיסיות; במצב "למעלה" היא נשארת
    // בעץ ברוחב 0, ולכן רק רוחב ממשי מעיד שהיא זו שמוצגת.
    final sideRect = _rectForGlobalKey(_windowKeys.tour.readingTabsSide);
    if (sideRect != null && sideRect.width > 1) {
      return sideRect;
    }
    final rect = _rectForGlobalKey(_windowKeys.tour.readingTabs, inflate: 0);
    if (rect == null) {
      return null;
    }
    return Rect.fromLTRB(
      rect.left - 36,
      rect.top - 4,
      rect.right,
      rect.bottom + 4,
    );
  }

  Rect? _navItemTourRect(int index) {
    if (index < 0 || index >= _windowKeys.tour.mainNavigationItems.length) {
      return null;
    }
    return _rectForGlobalKey(
      _windowKeys.tour.mainNavigationItems[index],
      inflate: 2,
    );
  }

  Rect? _navItemTourRectForScreen(Screen screen) {
    return _navItemTourRect(_navIndexForScreen(screen));
  }

  int _navIndexForScreen(Screen screen) {
    return _navData.indexWhere((item) => item.screen == screen);
  }

  Rect? _rectForGlobalKey(GlobalKey? key, {double inflate = 4}) {
    final context = key?.currentContext;
    if (context == null || !context.mounted) {
      return null;
    }
    // findRenderObject() can throw in debug mode if the element deactivates
    // between the mounted check and the layout callback — a Flutter-internal
    // race that context.mounted alone cannot prevent.
    RenderObject? renderObject;
    try {
      renderObject = context.findRenderObject();
    } catch (_) {
      return null;
    }
    if (renderObject is! RenderBox ||
        !renderObject.attached ||
        !renderObject.hasSize) {
      return null;
    }
    // ילד keep-alive שנגלל מחוץ ל-viewport עובר את בדיקות attached/hasSize,
    // אבל layoutOffset שלו ב-sliver הוא null ו-localToGlobal זורק.
    try {
      final topLeft = renderObject.localToGlobal(Offset.zero);
      return (topLeft & renderObject.size).inflate(inflate);
    } catch (_) {
      return null;
    }
  }

  void _scheduleTourTargetRebuilds({required int remainingFrames}) {
    if (remainingFrames <= 0) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) {
        return;
      }
      _tourOverlayEntry?.markNeedsBuild();
      _scheduleTourTargetRebuilds(remainingFrames: remainingFrames - 1);
    });
  }

  Future<void> _openTourGenesisInReader() async {
    // לא סוגרים טאבים פתוחים: הסיור פותח את בראשית בסוף רשימת הטאבים (ללא
    // insertAdjacent), כך שכל טאב טקסט קיים מעובד לפניו ב-PageView ומשחרר את
    // מפתחות הסיור לפני שבראשית מקבל אותם — בלי כפילות GlobalKeys.
    // אם בראשית כבר פתוח, openBook יתמקד בו במקום לפתוח טאב כפול.
    final frameCompleter = Completer<void>();
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => frameCompleter.complete(),
    );
    await frameCompleter.future;
    if (!mounted) return;
    try {
      final library = await DataRepository.instance.library;
      final book =
          _findBookByTitle(library, 'בראשית') ??
          TextBook(title: 'בראשית', fileType: 'txt');
      if (!mounted) return;
      openBook(context, book, 0, '', ignoreHistory: true);
    } catch (_) {
      if (!mounted) return;
      openBook(
        context,
        TextBook(title: 'בראשית', fileType: 'txt'),
        0,
        '',
        ignoreHistory: true,
      );
    }
  }

  Book? _findBookByTitle(library_model.Category category, String title) {
    for (final book in category.books) {
      if (book.title == title) {
        return book;
      }
    }
    for (final subCategory in category.subCategories) {
      final book = _findBookByTitle(subCategory, title);
      if (book != null) {
        return book;
      }
    }
    return null;
  }

  void _scheduleTourStartIfNeeded({required bool libraryLoaded}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_tourCubit.startIfNeeded(libraryLoaded: libraryLoaded)) {
        _tourStartedAutomaticallyThisLaunch = true;
      }
    });
  }

  /// מזהה יציב של הספר בחלונית הקריאה, ל-scope של `book:<bookUid>` בלוח.
  static String? _readingPaneBookUid(OpenedTab? pane) {
    if (pane is TextBookTab) return PluginBookIdentity.uidOf(pane.book);
    if (pane is PdfBookTab) return PluginBookIdentity.uidOf(pane.book);
    return null;
  }

  /// הצפיפות שנשלחה לתוספים ב-theme.changed האחרון; null לפני הראשון.
  AppDensity? _pluginThemeDensity;

  /// theme.changed לתוספים. ה-MaterialApp מתעדכן רק ב-frame הבא, כך
  /// ש-Theme.of(context) עדיין מחזיר את הצבעים הישנים. לכן ה-payload נבנה
  /// דטרמיניסטית מתוך [settings] (שכבר עדכני) ולא מ-Theme.
  void _dispatchThemeChanged(
    SettingsState settings,
    AppDensity density, {
    int? viewId,
  }) {
    _pluginThemeDensity = density;
    final brightness = settings.followSystemTheme
        ? WidgetsBinding.instance.platformDispatcher.platformBrightness
        : (settings.isDarkMode ? Brightness.dark : Brightness.light);
    final isDark = brightness == Brightness.dark;
    final seed = isDark ? settings.darkSeedColor : settings.seedColor;
    PluginRuntimeDispatcher.instance.dispatchEvent(
      'theme.changed',
      buildThemeChangedPayload(
        seed: seed,
        brightness: brightness,
        density: density,
      ),
      viewId: viewId,
    );
  }

  /// הצפיפות שבפועל התהפכה: החלון עבר את הסף של [AppDensity.isSmallWindow],
  /// או שההגדרה השתנתה. במקרה השני theme.changed כבר נשלח עם הצפיפות החדשה,
  /// ולא נשלח שוב.
  void _onEffectiveDensityChanged(AppDensity density) {
    if (density == _pluginThemeDensity) return;
    _dispatchThemeChanged(context.read<SettingsBloc>().state, density);
  }

  /// המערכת החליפה בהיר/כהה. רק ב"עקוב אחר המערכת" ה-MaterialApp מתחלף בלי
  /// שההגדרות השתנו, ולכן theme.changed לא נשלח מ-[BlocListener] של ההגדרות.
  void _onPlatformBrightnessChanged(Brightness _, int viewId) {
    final settings = context.read<SettingsBloc>().state;
    if (!settings.followSystemTheme) return;
    _dispatchThemeChanged(
      settings,
      _pluginThemeDensity ?? AppDensity.of(context),
      viewId: viewId,
    );
  }

  @override
  Widget build(BuildContext context) {
    // נקבע לפני בניית העץ: החלונית הצפה והעמודה הנעוצה נקראות ממקומות
    // שונים, ורק אחת מהן רשאית להחזיק את תוכן החלונית.
    final flyoutDockLimit = titleBarFlyoutDockWidth(
      MediaQuery.sizeOf(context).width,
    );
    final dockWidth = _flyout != null && _flyoutPinned && _usesSidePanels
        ? flyoutDockLimit
        : null;
    _flyoutDocked = dockWidth != null;
    final Widget content = MultiBlocProvider(
      providers: [
        BlocProvider.value(value: _calendarCubit),
        BlocProvider.value(value: _tourCubit),
      ],
      child: MultiBlocListener(
        listeners: [
          BlocListener<NavigationBloc, NavigationState>(
            listenWhen: (previous, current) =>
                previous.currentScreen != current.currentScreen ||
                (!previous.isLibraryEmpty && current.isLibraryEmpty),
            listener: (context, state) {
              if (_lastScreen == Screen.library &&
                  _splashReadinessSubscription != null &&
                  (state.currentScreen != Screen.library ||
                      state.isLibraryEmpty)) {
                _splashReadinessSubscription?.cancel();
                _splashReadinessSubscription = null;
                _hasScheduledSplashReveal = false;
                _scheduleSplashReveal();
              }
              if (state.currentScreen == _lastScreen) return;
              PluginRuntimeDispatcher.instance.dispatchEvent(
                'navigation.changed',
                {'screen': state.currentScreen.name},
              );
              _handleNavigationChange(context, state);
            },
          ),
          BlocListener<WorkspaceBloc, WorkspaceState>(
            listenWhen: (previous, current) =>
                previous.activeWorkspaceId != current.activeWorkspaceId ||
                (previous.isLoading && !current.isLoading),
            listener: (context, state) {
              PluginRuntimeDispatcher.instance.dispatchEvent(
                'workspace.changed',
                {'workspaceId': state.activeWorkspaceId},
              );
            },
          ),
          BlocListener<WorkspaceBloc, WorkspaceState>(
            listenWhen: (previous, current) =>
                previous.activeWorkspaceId != current.activeWorkspaceId ||
                previous.activeWorkspace?.name !=
                    current.activeWorkspace?.name ||
                (previous.isLoading && !current.isLoading),
            listener: (context, state) {
              final workspace = state.activeWorkspace;
              context.read<HistoryBloc>().add(
                SetCurrentWorkspaceName(
                  workspace?.name,
                  workspaceId: workspace?.id,
                ),
              );
            },
          ),
          // ריענון הספרייה אחרי עדכון, ואישור הורדה מלאה. מוגדר כאן (לא
          // ב-LibraryBrowser) כדי שיהיה mounted גם כשנפתחים למסך אחר.
          BlocListener<LibraryUpdateBloc, LibraryUpdateState>(
            listenWhen: LibraryUpdateState.hasRefreshRelevantChange,
            listener: (context, state) {
              if ((state.status == LibraryUpdateStatus.completed ||
                      state.status == LibraryUpdateStatus.error) &&
                  state.hasUpdate) {
                // ה-bloc משותף לחלונות ה-Dart: הבעלים מרענן ומאנדקס פעם אחת,
                // והשאר מקבלים את העץ מ-LibraryChangedInOtherWindow.
                if (!_ownsSharedLibraryUpdate) return;
                final requestId = _nextIndexRequestId++;
                _startupRefreshWait.attachRequest(requestId);
                _pendingIndexRequests[requestId] = (
                  // אחרי הורדה מלאה אין דיווח מי השתנה, וכך גם כששינו טבלאות
                  // שאינן ניתנות למיפוי לספרים — נדרשת השוואת טביעות-אצבע.
                  reconcile:
                      state.isFullDownloadPlan ||
                      state.requiresFullIndexRefresh,
                  respectAutoUpdateSetting: true,
                );
                context.read<LibraryBloc>().add(
                  RefreshLibrary(
                    changedBookKeys: {
                      for (final id in state.changedBookIds)
                        BookIdentity.officialBookKey(id),
                    },
                    requestIds: {requestId},
                  ),
                );
                if (state.appliedReleaseTags.isNotEmpty) {
                  unawaited(
                    LibraryChangesNotes.instance.afterLibraryUpdate(
                      state.appliedReleaseTags,
                      fetch: !context.read<LibraryUpdateBloc>().isMirrorRun,
                    ),
                  );
                }
              } else if (state.status ==
                      LibraryUpdateStatus.needsFullConfirmation &&
                  _showsSharedPrompts) {
                _promptFullDownload(context, state);
              }
            },
          ),
          BlocListener<LibraryBloc, LibraryState>(
            listenWhen: LibraryState.reloadCompleted,
            listener: (context, state) {
              _startupWorkGate.markLibraryLoaded();
              _tryStartDeferredStartupWork();
              // צורכת את הקטלוג שנטען, בלי getLibrary שמתחרה בספר הפעיל בעלייה.
              // בכשל, קריאה ל-library בונה את הקטלוג שוב ונכשלת בלי מאזין.
              if (state.error == null) {
                unawaited(
                  DataRepository.instance.library.then((library) {
                    if (!mounted || !context.mounted) return;
                    // חיתוך החיפוש בספר משווה בסדר המיפוי, גם בחלון משני.
                    IndexingRepository.invalidateBookOrder();
                    // העץ המלא: ספר מוסתר שעדיין באינדקס ימוין במקומו.
                    context.read<IndexingBloc>()
                      ..add(SyncBookOrder(library))
                      ..add(ReconcileHiddenIndex(library));
                    _checkAndStartIndexing(context, library);
                    // ניקוי יתומים חייב לקבל את העץ המלא, כולל מהדורות מחוץ לעץ.
                    context.read<IndexingBloc>().add(
                      DropOrphanedIndexEntries(library),
                    );
                    if (state.error == null) {
                      context.read<TabsBloc>().add(
                        const RefreshCatalogTitles(),
                      );
                      unawaited(
                        PersonalNotesUserBookKeys()
                            .assignPending(library)
                            .catchError(
                              (Object e) => debugPrint(
                                'Personal notes user-book keys failed: $e',
                              ),
                            ),
                      );
                    }
                  }),
                );
              }
              final navigationState = context.read<NavigationBloc>().state;
              if (navigationState.hasCheckedLibrary &&
                  !navigationState.isLibraryEmpty) {
                if (_tourCubit.startIfNeeded(libraryLoaded: true)) {
                  _tourStartedAutomaticallyThisLaunch = true;
                }
              }
            },
          ),
          // כל אותות האינדוקס של רענון נפלטים ב-state אחד, ולכן ההחלטה כולה
          // כאן — כך שאין מסלולים חופפים שמאנדקסים את אותם ספרים פעמיים.
          // לא נתלה ב-reloadCompleted: handler מקבילי שפולט isLoading=false
          // באמצע הרענון היה מפיל את המעבר, והאינדוקס היה נדלג.
          BlocListener<LibraryBloc, LibraryState>(
            listenWhen: (previous, current) =>
                (current.completedRefreshRequestIds?.isNotEmpty ?? false) ||
                (current.failedRefreshRequestIds?.isNotEmpty ?? false) ||
                (current.newBooksToIndex?.isNotEmpty ?? false) ||
                (current.changedBooksToIndex?.isNotEmpty ?? false) ||
                (current.booksToCheckForIndex?.isNotEmpty ?? false),
            listener: (context, state) async {
              final startupRefreshId = _startupRefreshWait.requestId;
              final completedIds = state.completedRefreshRequestIds;
              final failedIds = state.failedRefreshRequestIds;
              try {
                if (failedIds != null) {
                  for (final id in failedIds) {
                    _pendingIndexRequests.remove(id);
                  }
                }
                if (state.error != null ||
                    state.library == null ||
                    !mounted ||
                    !context.mounted) {
                  return;
                }
                if (startupRefreshId != null &&
                    (completedIds?.contains(startupRefreshId) ?? false) &&
                    _startupFullReindexPending) {
                  resolveCompletedIndexRequests(
                    pendingRequests: _pendingIndexRequests,
                    completedRequestIds: completedIds,
                  );
                  return;
                }
                final library = await DataRepository.instance.library;
                if (!mounted || !context.mounted) return;
                final resolved = resolveCompletedIndexRequests(
                  pendingRequests: _pendingIndexRequests,
                  completedRequestIds: completedIds,
                );
                final plan = buildRefreshIndexingPlan(
                  library: library,
                  newBooks: state.newBooksToIndex ?? const [],
                  changedBooks: state.changedBooksToIndex ?? const [],
                  checkBooks: state.booksToCheckForIndex ?? const [],
                  indexWholeLibrary: resolved.indexWholeLibrary,
                  reconcile: resolved.reconcile,
                  indexUpdateMode: refreshIndexUpdateMode(
                    context.read<SettingsBloc>().state.indexUpdateMode,
                    respectSetting: resolved.respectAutoUpdateSetting,
                  ),
                );
                final indexingBloc = context.read<IndexingBloc>();
                final waitForBatch =
                    _startupIndexingBeforeUpdate &&
                    startupRefreshId != null &&
                    (completedIds?.contains(startupRefreshId) ?? false) &&
                    plan.any((event) => event is IndexingWorkEvent);
                if (waitForBatch) {
                  _startupWorkGate.markStartupIndexingBatchPending();
                }
                for (final event in plan) {
                  indexingBloc.add(event);
                }
                if (waitForBatch) {
                  indexingBloc.add(
                    IndexingWorkBarrier(onSettled: _onStartupIndexingSettled),
                  );
                }
              } finally {
                _startupRefreshWait.settle(state);
              }
            },
          ),
          BlocListener<LibraryBloc, LibraryState>(
            listenWhen: (previous, current) =>
                shouldDispatchHebrewBooksPathChange(current),
            listener: (context, state) {
              PluginRuntimeDispatcher.instance.dispatchEvent(
                'settings.changed',
                hebrewBooksPathSettingsChangedPayload(
                  state.changedHebrewBooksPath!,
                ),
              );
            },
          ),
          BlocListener<IndexingBloc, IndexingState>(
            listenWhen: (previous, current) =>
                (previous is IndexingInProgress) !=
                (current is IndexingInProgress),
            listener: (context, state) {
              _startupWorkGate.markIndexingRunning(state is IndexingInProgress);
              _tryStartDeferredStartupWork();
            },
          ),
          BlocListener<IndexingBloc, IndexingState>(
            listener: (context, state) {
              final cubit = context.read<WorkStatusCubit>();
              if (state is IndexingInProgress &&
                  shouldShowIndexingWorkStatus(
                    state,
                    isShown: cubit.state.items.containsKey(
                      kIndexingWorkStatusId,
                    ),
                  )) {
                final indexingBloc = context.read<IndexingBloc>();
                cubit.upsert(
                  indexingWorkStatusItem(
                    state,
                    onTogglePause: () => indexingBloc.add(
                      state.isPaused ? ResumeIndexing() : PauseIndexing(),
                    ),
                    onToggleEconomy: () => context.read<SettingsBloc>().add(
                      UpdateIndexingResourceMode(
                        state.isEconomy
                            ? IndexingResourceMode.normal
                            : IndexingResourceMode.economy,
                      ),
                    ),
                    onTap: _openIndexingSettings,
                  ),
                );
              } else {
                cubit.remove(kIndexingWorkStatusId);
                if (state is IndexingComplete && !state.isClean) {
                  UiSnack.show(
                    LibraryMessages.indexingCompleted(state.failures),
                    onTap: _openErrorLogFile,
                  );
                }
              }
            },
          ),
          BlocListener<LibraryUpdateBloc, LibraryUpdateState>(
            listenWhen: (previous, current) =>
                previous.status != current.status ||
                previous.message != current.message ||
                previous.bytesDownloaded != current.bytesDownloaded ||
                previous.applyProgress != current.applyProgress,
            listener: (context, state) {
              final cubit = context.read<WorkStatusCubit>();
              final item = libraryUpdateWorkStatusItem(
                state,
                onRetry: () => context.read<LibraryUpdateBloc>().add(
                  const RetryLibraryUpdate(),
                ),
                onChooseDelta: () => context.read<LibraryUpdateBloc>().add(
                  const ConfirmHeavyDelta(),
                ),
                onChooseFullDownload: () => context
                    .read<LibraryUpdateBloc>()
                    .add(const ConfirmFullDownload()),
                collapsible: DeviceChrome.hasWindowCaption,
              );
              if (item == null) {
                cubit.remove(kLibraryUpdateWorkStatusId);
              } else {
                cubit.upsert(item);
              }
            },
          ),
          BlocListener<SettingsBloc, SettingsState>(
            listenWhen: (previous, current) {
              // fire on first load or any change to plugin-visible settings
              if (previous == SettingsState.initial() &&
                  current != SettingsState.initial()) {
                return true;
              }
              return previous.isDarkMode != current.isDarkMode ||
                  previous.followSystemTheme != current.followSystemTheme ||
                  previous.seedColor != current.seedColor ||
                  previous.darkSeedColor != current.darkSeedColor ||
                  previous.fontSize != current.fontSize ||
                  previous.fontFamily != current.fontFamily ||
                  previous.commentatorsFontFamily !=
                      current.commentatorsFontFamily ||
                  previous.fontBold != current.fontBold ||
                  previous.commentatorsFontBold !=
                      current.commentatorsFontBold ||
                  previous.commentatorsFontSize !=
                      current.commentatorsFontSize ||
                  previous.lineHeight != current.lineHeight ||
                  previous.showTeamim != current.showTeamim ||
                  previous.defaultRemoveNikud != current.defaultRemoveNikud ||
                  previous.removeNikudFromTanach !=
                      current.removeNikudFromTanach ||
                  previous.replaceHolyNames != current.replaceHolyNames ||
                  previous.holyNameStyle != current.holyNameStyle ||
                  previous.libraryViewMode != current.libraryViewMode ||
                  previous.copyWithHeaders != current.copyWithHeaders ||
                  previous.copyHeaderFormat != current.copyHeaderFormat ||
                  previous.settingsLanguageCode != current.settingsLanguageCode;
            },
            listener: (context, current) {
              final previous = _prevSettingsState;
              _prevSettingsState = current;

              // --- settings.changed: one event per changed key (allowlist only) ---
              void dispatch(String key, dynamic value) {
                PluginRuntimeDispatcher.instance.dispatchEvent(
                  'settings.changed',
                  {'key': key, 'newValue': value},
                );
              }

              if (previous.isDarkMode != current.isDarkMode) {
                dispatch(SettingsRepository.keyDarkMode, current.isDarkMode);
              }
              if (previous.settingsLanguageCode !=
                  current.settingsLanguageCode) {
                dispatch(
                  SettingsRepository.keySettingsLanguage,
                  pluginLocalePayload(
                    code: current.settingsLanguageCode,
                  )['language']!,
                );
              }
              if (previous.followSystemTheme != current.followSystemTheme) {
                dispatch(
                  SettingsRepository.keyFollowSystemTheme,
                  current.followSystemTheme,
                );
              }
              if (previous.seedColor != current.seedColor) {
                dispatch(
                  SettingsRepository.keySwatchColor,
                  current.seedColor.toARGB32().toRadixString(16),
                );
              }
              if (previous.darkSeedColor != current.darkSeedColor) {
                dispatch(
                  SettingsRepository.keyDarkSwatchColor,
                  current.darkSeedColor.toARGB32().toRadixString(16),
                );
              }
              if (previous.fontSize != current.fontSize) {
                dispatch(SettingsRepository.keyFontSize, current.fontSize);
              }
              if (previous.fontFamily != current.fontFamily) {
                dispatch(SettingsRepository.keyFontFamily, current.fontFamily);
              }
              if (previous.commentatorsFontFamily !=
                  current.commentatorsFontFamily) {
                dispatch(
                  SettingsRepository.keyCommentatorsFontFamily,
                  current.commentatorsFontFamily,
                );
              }
              if (previous.commentatorsFontSize !=
                  current.commentatorsFontSize) {
                dispatch(
                  SettingsRepository.keyCommentatorsFontSize,
                  current.commentatorsFontSize,
                );
              }
              if (previous.lineHeight != current.lineHeight) {
                dispatch(SettingsRepository.keyLineHeight, current.lineHeight);
              }
              if (previous.textDisplayPolicy != current.textDisplayPolicy) {
                dispatch(
                  SettingsRepository.keyTextDisplayPolicy,
                  jsonEncode(current.textDisplayPolicy.toJson()),
                );
              }
              if (previous.libraryViewMode != current.libraryViewMode) {
                dispatch(
                  SettingsRepository.keyLibraryViewMode,
                  current.libraryViewMode,
                );
              }
              if (previous.copyWithHeaders != current.copyWithHeaders) {
                dispatch(
                  SettingsRepository.keyCopyWithHeaders,
                  current.copyWithHeaders,
                );
              }
              if (previous.copyHeaderFormat != current.copyHeaderFormat) {
                dispatch(
                  SettingsRepository.keyCopyHeaderFormat,
                  current.copyHeaderFormat,
                );
              }

              // --- theme.changed: only when visual theme changes ---
              final isThemeChange =
                  previous.isDarkMode != current.isDarkMode ||
                  previous.followSystemTheme != current.followSystemTheme ||
                  previous.seedColor != current.seedColor ||
                  previous.darkSeedColor != current.darkSeedColor ||
                  previous.fontSize != current.fontSize ||
                  previous.fontFamily != current.fontFamily ||
                  previous.lineHeight != current.lineHeight ||
                  previous.commentatorsFontFamily !=
                      current.commentatorsFontFamily ||
                  previous.commentatorsFontSize !=
                      current.commentatorsFontSize ||
                  previous.compactMenuMode != current.compactMenuMode ||
                  previous.compactMenuModeIsSet != current.compactMenuModeIsSet;
              if (isThemeChange) {
                _dispatchThemeChanged(
                  current,
                  AppDensity(
                    isCompact: current.compactMenuModeFor(
                      isSmallWindow: AppDensity.isSmallWindow(
                        View.of(context).physicalSize /
                            View.of(context).devicePixelRatio,
                      ),
                    ),
                  ),
                );
              }
            },
          ),
          if (_duties.isProcessOwner) indexingResourceModeListener(),
          // החלטת האינדוקס בעלייה נמצאת ב-listener של טעינת הספרייה; כאן רק
          // שינוי מצב העדכון אחריה (ה-bloc נוצר כבר עם ההגדרות השמורות).
          BlocListener<SettingsBloc, SettingsState>(
            listenWhen: (previous, current) =>
                previous.indexUpdateMode != current.indexUpdateMode,
            listener: (context, state) {
              final previous = _indexUpdateMode;
              _indexUpdateMode = state.indexUpdateMode;
              DataRepository.instance.library.then((library) {
                if (!mounted || !context.mounted) return;
                final indexingBloc = context.read<IndexingBloc>();
                for (final event in indexUpdateModeChangePlan(
                  library,
                  previous: previous,
                  current: state.indexUpdateMode,
                )) {
                  indexingBloc.add(event);
                }
              });
            },
          ),
          BlocListener<SettingsBloc, SettingsState>(
            listenWhen: (previous, current) =>
                previous.indexPdfBooks != current.indexPdfBooks,
            listener: (context, state) {
              if (!_duties.isProcessOwner) return;
              DataRepository.instance.library.then((library) {
                if (!mounted || !context.mounted) return;
                final indexingBloc = context.read<IndexingBloc>();
                for (final event in indexPdfBooksChangePlan(
                  library,
                  indexPdfBooks: state.indexPdfBooks,
                  mode: state.indexUpdateMode,
                )) {
                  indexingBloc.add(event);
                }
              });
            },
          ),
          BlocListener<TabsBloc, TabsState>(
            // גם החלפת חלונית פעילה היא החלפת הספר הפתוח מבחינת התוספים.
            listenWhen: (previous, current) =>
                previous.currentTab != current.currentTab ||
                previous.readingPane != current.readingPane,
            listener: (context, state) {
              final currentTab = state.currentTab;
              // הטאב הפעיל אוכלס (אסינכרונית בעלייה) — כעת אפשר לתזמן את חשיפת
              // החלון המלא תוך מתן עדיפות לספר הפעיל. no-op אם כבר תוזמן/נחשף.
              _scheduleSplashReveal();
              // טאב שנפתח/נבחר כשהמסך כבר "עיון" אינו משנה את הניווט, ולכן
              // רק כאן מתגלה עמוד ראשי שהתאפס למקום אחר.
              final screen = context.read<NavigationBloc>().state.currentScreen;
              if (screen == Screen.reading || screen == Screen.search) {
                unawaited(_syncPageWithState());
              }
              if (currentTab != null) {
                int tabIndex = 0;
                if (currentTab is TextBookTab) tabIndex = currentTab.index;
                if (currentTab is PdfBookTab) tabIndex = currentTab.pageNumber;
                _tourCubit.recordInteraction(
                  TourInteraction(
                    type: TourInteractionType.currentTabChanged,
                    primaryValue: currentTab.title,
                  ),
                );
                if (currentTab is TextBookTab) {
                  _tourCubit.recordInteraction(
                    TourInteraction(
                      type: TourInteractionType.openedTextBook,
                      primaryValue: currentTab.title,
                    ),
                  );
                }
                if (currentTab is CombinedTab) {
                  _tourCubit.recordInteraction(
                    TourInteraction(
                      type: TourInteractionType.sideBySideEnabled,
                      primaryValue: currentTab.title,
                    ),
                  );
                }
                // החלונית הקוראת ולא הטאב: טאב כלי אינו ספר כלל.
                final pane = state.readingPane;
                if (pane != null) {
                  final paneBook = pane is TextBookTab
                      ? pane.book
                      : (pane is PdfBookTab ? pane.book : null);
                  PluginRuntimeDispatcher.instance.dispatchEvent(
                    'reader.current_book_changed',
                    {
                      'book': pane.title,
                      'bookId': pane.title,
                      'id': paneBook?.id,
                      'type': paneBook != null
                          ? PluginBookIdentity.typeOf(paneBook)
                          : null,
                      'source': paneBook != null
                          ? PluginBookIdentity.sourceOf(paneBook)
                          : null,
                      'index': pane is TextBookTab
                          ? pane.index
                          : (pane is PdfBookTab ? pane.pageNumber : tabIndex),
                    },
                  );
                }
              }
            },
          ),
          // מעבר כרטיסיה או חלונית מציג את הסרגלים שהוסתרו בגלילה.
          BlocListener<TabsBloc, TabsState>(
            listenWhen: (previous, current) =>
                previous.currentTab != current.currentTab ||
                previous.activePane != current.activePane,
            listener: (_, _) => _showHiddenChrome(),
          ),
          // הכרטיסיות של החלון ב-Jump List של שורת המשימות (Windows; #7933).
          BlocListener<TabsBloc, TabsState>(
            listenWhen: (previous, current) =>
                !identical(previous.tabs, current.tabs),
            listener: (context, state) => WindowsJumpListService.instance
                .updateWindow(_windowKeys.id, state.tabs),
          ),
          // המטמון שייך לחלון ומקבל שינויי רשימה גם כשעמוד הכרטיסיות מוסתר.
          BlocListener<TabsBloc, TabsState>(
            listenWhen: (previous, current) =>
                !identical(previous.tabs, current.tabs),
            listener: (context, state) =>
                _windowKeys.tabThumbnails.retainOnly(state.tabs),
          ),
          // כותרת החלון עוקבת אחרי הכרטיסיה הפעילה, כמו בדפדפן.
          //
          // ⚠️ גם על החלפת כרטיסיה ולא רק על שינוי הרשימה: הכותרת מתארת את
          // הכרטיסיה **הפעילה**, וזו משתנה בלי שהרשימה תיגע.
          BlocListener<TabsBloc, TabsState>(
            listenWhen: (previous, current) =>
                !identical(previous.tabs, current.tabs) ||
                previous.currentTabIndex != current.currentTabIndex ||
                previous.currentTab?.title != current.currentTab?.title,
            listener: (context, state) => unawaited(
              WindowTitleSync.of(context).syncIfSupported(
                state.currentTab?.title,
                tabCount: state.tabs.length,
              ),
            ),
          ),
          // settings.changed עבור selectedCity ו-calendarType —
          // שדות אלה נמצאים ב-CalendarState ולא ב-SettingsState
          BlocListener<CalendarCubit, CalendarState>(
            listenWhen: (previous, current) =>
                previous.selectedCity != current.selectedCity ||
                previous.calendarType != current.calendarType,
            listener: (context, current) {
              final previous = _prevCalendarState;
              _prevCalendarState = current;
              if (previous == null) return;
              if (previous.selectedCity != current.selectedCity) {
                PluginRuntimeDispatcher.instance.dispatchEvent(
                  'settings.changed',
                  {
                    'key': SettingsRepository.keySelectedCity,
                    'newValue': current.selectedCity,
                  },
                );
              }
              if (previous.calendarType != current.calendarType) {
                PluginRuntimeDispatcher.instance.dispatchEvent(
                  'settings.changed',
                  {
                    'key': SettingsRepository.keyCalendarType,
                    'newValue': current.calendarType.toString(),
                  },
                );
              }
            },
          ),
          // רענון לוח כשמשתנה הספר הפתוח (book-scope events)
          BlocListener<TabsBloc, TabsState>(
            listenWhen: (previous, current) =>
                previous.readingPane?.title != current.readingPane?.title,
            listener: (context, state) {
              final pane = state.readingPane;
              final workspaceId = context
                  .read<WorkspaceBloc>()
                  .state
                  .activeWorkspaceId;
              _calendarCubit.refreshPluginEvents(
                currentBookId: pane?.title,
                currentBookUid: _readingPaneBookUid(pane),
                currentWorkspaceId: workspaceId,
              );
            },
          ),
          // רענון לוח כשמשתנה ה-workspace (workspace-scope events)
          BlocListener<WorkspaceBloc, WorkspaceState>(
            listenWhen: (previous, current) =>
                previous.activeWorkspaceId != current.activeWorkspaceId,
            listener: (context, state) {
              final workspaceId = state.activeWorkspaceId;
              final pane = context.read<TabsBloc>().state.readingPane;
              _calendarCubit.refreshPluginEvents(
                currentWorkspaceId: workspaceId,
                currentBookId: pane?.title,
                currentBookUid: _readingPaneBookUid(pane),
              );
            },
          ),
          // הסרת תוסף סוגרת את הכרטיסיה הפתוחה שלו. ההסרה יכולה להגיע מכמה
          // מסכים, ולכן מגיבים לרשימה המעודכנת ולא לאירוע ההסרה עצמו.
          BlocListener<PluginSystemBloc, PluginSystemState>(
            listenWhen: (_, current) => current is PluginSystemLoaded,
            listener: (context, _) {
              closeUninstalledPluginTabs(context);
              retitleFallbackPluginTabs(context);
            },
          ),
          // אותו ניקוי בכיוון ההפוך: כרטיסיה של תוסף שהוסר יכולה להגיע
          // מסביבת עבודה שלא הייתה פעילה בזמן המחיקה, או משחזור הכרטיסיות
          // בעלייה — שם היא נטענת אחרי שרשימת התוספים כבר עודכנה.
          BlocListener<TabsBloc, TabsState>(
            listenWhen: (previous, current) =>
                !listEquals(previous.tabs, current.tabs),
            listener: (context, _) {
              closeUninstalledPluginTabs(context);
              retitleFallbackPluginTabs(context);
            },
          ),
          // טעינת התוספים מרעננת גם אירועי לוח שנמחקו או אופסו במסד.
          BlocListener<PluginSystemBloc, PluginSystemState>(
            listenWhen: (_, current) => current is PluginSystemLoaded,
            listener: (context, _) async {
              try {
                final pane = context.read<TabsBloc>().state.readingPane;
                await _calendarCubit.refreshPluginEvents(
                  currentWorkspaceId: context
                      .read<WorkspaceBloc>()
                      .state
                      .activeWorkspaceId,
                  currentBookId: pane?.title,
                  currentBookUid: _readingPaneBookUid(pane),
                );
              } catch (error) {
                debugPrint('Plugin calendar refresh failed: $error');
              }
            },
          ),
          BlocListener<PluginSystemBloc, PluginSystemState>(
            listenWhen: (_, current) =>
                current is PluginSystemInstallRequiresPermissions ||
                current is PluginSystemDevInstallRequiresPermissions ||
                current is PluginSystemOverwriteRequired ||
                current is PluginSystemDuplicateNameDetected,
            listener: (context, state) =>
                _pluginInstallDialogQueue.enqueue(state),
          ),
        ],
        child: BlocBuilder<NavigationBloc, NavigationState>(
          builder: (context, state) {
            // הדפים נבנים פעם אחת ונשמרים. LibraryBrowser כבד ו-PageView בונה גם את
            // שכני העמוד, ולכן הוא נבנה רק כשמבקשים את הספרייה; עד אז placeholder.
            final libraryBuildDecision = resolveLibraryPageBuildDecision(
              hasBuiltRealPage: _hasBuiltRealLibraryPage,
              currentScreen: state.currentScreen,
            );

            if (libraryBuildDecision ==
                LibraryPageBuildDecision.buildRealPage) {
              _cachedLibraryPage = KeepAlivePage(
                key: const ValueKey('page-library'),
                child: LibraryBrowser(key: _windowKeys.libraryBrowser),
              );
              _hasBuiltRealLibraryPage = true;
            } else if (libraryBuildDecision ==
                LibraryPageBuildDecision.usePlaceholder) {
              _cachedLibraryPage = const SizedBox.shrink();
            }

            _cachedReadingScreen ??= ContentDirectionality(
              child: ReadingScreen(
                key: _readingScreenKey,
                onFindRefRequested: () => _handleFindRefOpen(context),
                onLibraryRequested: _requestLibrary,
              ),
            );
            _cachedSettingsPage ??= KeepAlivePage(
              key: const ValueKey('page-settings'),
              child: MySettingsScreen(
                key: _settingsScreenKey,
                controller: _settingsScreenController,
              ),
            );

            if (state.hasCheckedLibrary) {
              _scheduleTourStartIfNeeded(libraryLoaded: !state.isLibraryEmpty);
            }
            _scheduleTourOverlayInsert();

            // ב-Android 15+ (targetSdk 35+) edge-to-edge נכפה: שורת הסטטוס
            // והניווט שקופות תמיד, וה-SafeArea דוחף את התוכן מתחתן — כך שללא
            // צביעה מפורשת מתגלה מאחוריהן רקע החלון הנייטיב (שחור ב-night
            // theme). _EdgeToEdgeShell צובע כל אזור inset בצבע הסרגל הצמוד
            // אליו וקובע את ניגודיות אייקוני המערכת. שורת הסטטוס נצבעת כצבע
            // ה-CustomTitleBar (titleBarUsesReaderStyle)
            // ואזור הניווט התחתון כצבע ה-NavigationBar, כדי שלא ייווצר תפר.
            final hasOpenTabs = context.select(
              (TabsBloc bloc) => bloc.state.hasOpenTabs,
            );
            final useReaderStyle = titleBarUsesReaderStyle(
              context,
              screen: state.currentScreen,
              hasOpenTabs: hasOpenTabs,
              readingTabsOnSide: context.select(
                (SettingsBloc bloc) => bloc.state.readingTabsOnSide,
              ),
            );
            final isImmersive = FullscreenHelper.shouldUseImmersiveLayout(
              platform: defaultTargetPlatform,
              isFullscreen: context.select(
                (WindowFullscreenCubit cubit) => cubit.state,
              ),
              screen: state.currentScreen,
              hasOpenTabs: hasOpenTabs,
            );
            return _EdgeToEdgeShell(
              topColor: useReaderStyle
                  ? AppSurfaces.readerBackground(context)
                  : AppSurfaces.panelBackground(context),
              bottomColor: AppSurfaces.panelBackground(context),
              child: KeyboardShortcuts(
                onFindRefRequested: () => _handleFindRefOpen(context),
                onNewSearchRequested: () => _handleSearchTabOpen(context),
                onLibraryRequested: _toggleLibraryPanel,
                onAdvancedSearchRequested: _openAdvancedSearch,
                settingsController: _settingsScreenController,
                child: MyUpdatWidget(
                  child: PopScope(
                    canPop: !Platform.isAndroid,
                    onPopInvokedWithResult: (didPop, _) {
                      if (didPop) return;
                      _handleAndroidBackPress();
                    },
                    child: Scaffold(
                      // בדסקטופ המקלדת הווירטואלית לא קיימת; במובייל חייבים
                      // resize כדי שכפתורי שמירה לא ייחסמו מאחורי המקלדת.
                      resizeToAvoidBottomInset:
                          Platform.isAndroid || Platform.isIOS,
                      body: Stack(
                        key: _bodyStackKey,
                        children: [
                          Column(
                            children: [
                              if (!isImmersive)
                                // מסגרת החלון יושבת מעל ה-scrim של פאנל הכלים;
                                // Listener פסיבי סוגר בלי לחטוף את הלחיצה.
                                // הכיווניות עוטפת מבחוץ: פס הכותרת קורא אותה
                                // גם ב-State שלו (זיהוי חצי לשונית מפוצלת).
                                ChromeDirectionality(
                                  child: Listener(
                                    behavior: HitTestBehavior.translucent,
                                    onPointerDown: (_) {
                                      _closeToolsLauncher();
                                      _closeSidePanel();
                                    },
                                    child: CustomTitleBar(
                                      onReadingSettingsPressed:
                                          _toggleReadingSettingsPanel,
                                      isReadingSettingsPanelOpen:
                                          _isReadingSettingsPanelOpen,
                                    ),
                                  ),
                                ),
                              Expanded(
                                child: Builder(
                                  builder: (context) {
                                    // לפי גודל החלון, כמו בסרגל הכותרת, ולא לפי
                                    // הכיוון (DESIGN_SYSTEM §5.2): עמודה בכל חלון
                                    // שאינו צר, וגם בחלון צר ונמוך (טלפון קטן
                                    // לרוחב), שבו הגובה הוא האילוץ (q12 Q8).
                                    final wide =
                                        WindowClass.usesSideNavigationOf(
                                          context,
                                        );
                                    _handleNavAxisChange(context, wide);

                                    final showSideTabs =
                                        wide &&
                                        !isImmersive &&
                                        hasOpenTabs &&
                                        context.select<SettingsBloc, bool>(
                                          (b) => b.state.readingTabsOnSide,
                                        );
                                    final toolsInReadingPage =
                                        state.currentScreen == Screen.reading ||
                                        state.currentScreen == Screen.search;
                                    final toolsLauncher = _buildOverlayPanels();
                                    _pages = _buildPagesList(
                                      showSideTabs: showSideTabs,
                                      toolsLauncher: toolsInReadingPage
                                          ? toolsLauncher
                                          : null,
                                    );

                                    final pageView = Stack(
                                      children: [
                                        // הכרום מתהפך לפי שפת הממשק; המסכים
                                        // עצמם והטקסט התורני נשארים RTL.
                                        ContentDirectionality(
                                          child: PageView(
                                            controller: pageController,
                                            scrollDirection: wide
                                                ? Axis.vertical
                                                : Axis.horizontal,
                                            physics:
                                                const NeverScrollableScrollPhysics(),
                                            children: _pages,
                                          ),
                                        ),
                                        if (!toolsInReadingPage) toolsLauncher,
                                      ],
                                    );

                                    final isLandscape = wide;
                                    final isCompactRail = AppDensity.of(
                                      context,
                                    ).isCompact;
                                    final railWidth = isCompactRail
                                        ? NavRailItem.compactWidth
                                        : NavRailItem.width;
                                    final showRail =
                                        isLandscape && !isImmersive;
                                    // צורת העץ קבועה בשני הכיוונים: הסתרה היא
                                    // מידה 0 ולא הוצאה מהעץ — החלפת Row/Column
                                    // הורסת את ה-PageView וכל מסך (כולל WebView
                                    // של תוסף פתוח) נבנה מאפס בכל שינוי כיוון.
                                    _showChromeOnNewPage(state.currentScreen);
                                    return ChromeAutoHideScope(
                                      controller: _chromeAutoHide,
                                      // טלפון בלבד: יש סרגל תחתון. לא עם קורא
                                      // מסך, שבו הסרגל המוסתר היה נעלם ממנו.
                                      enabled:
                                          !isLandscape &&
                                          !isImmersive &&
                                          !MediaQuery.accessibleNavigationOf(
                                            context,
                                          ),
                                      child: ChromeDirectionality(
                                        child: Column(
                                          children: [
                                            Expanded(
                                              child: Row(
                                                children: [
                                                  SizedBox(
                                                    width: showRail
                                                        ? railWidth
                                                        : 0,
                                                    child: !showRail
                                                        ? null
                                                        : Column(
                                                            children: [
                                                              Expanded(
                                                                child: _buildNavRail(
                                                                  context,
                                                                  state,
                                                                  compact:
                                                                      isCompactRail,
                                                                ),
                                                              ),
                                                            ],
                                                          ),
                                                  ),
                                                  SizedBox(
                                                    width: showRail ? 1 : 0,
                                                    child: !showRail
                                                        ? null
                                                        // "לבן": קו האזורים (#2850).
                                                        : VerticalDivider(
                                                            thickness: 1,
                                                            width: 1,
                                                            color:
                                                                AppSurfaces.regionBorder(
                                                                  context,
                                                                ),
                                                          ),
                                                  ),
                                                  // עמודת החלונית הנעוצה; תמיד
                                                  // בעץ, במידה 0 כשאין.
                                                  SizedBox(
                                                    width: dockWidth ?? 0,
                                                    child: dockWidth == null
                                                        ? null
                                                        : Material(
                                                            color:
                                                                AppSurfaces.panelBackground(
                                                                  context,
                                                                ),
                                                            shape: BorderDirectional(
                                                              end: BorderSide(
                                                                color:
                                                                    AppSurfaces.regionBorder(
                                                                      context,
                                                                    ) ??
                                                                    Theme.of(
                                                                      context,
                                                                    ).dividerColor,
                                                              ),
                                                            ),
                                                            child:
                                                                _buildFlyoutContent(
                                                                  _flyout!,
                                                                  canPin: true,
                                                                ),
                                                          ),
                                                  ),
                                                  Expanded(
                                                    child: RepaintBoundary(
                                                      child: pageView,
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            ),
                                            // ילד עוקב ל-pageView — הוספה/הסרה שלו
                                            // אינה מזיזה את הסלוטים שלפניו.
                                            if (!isLandscape && !isImmersive)
                                              ChromeAutoHide(
                                                keepBottomInset: true,
                                                child: _buildBottomNavBar(
                                                  state,
                                                ),
                                              ),
                                          ],
                                        ),
                                      ),
                                    );
                                  },
                                ),
                              ),
                            ],
                          ),
                          if (_flyout case final kind? when !_flyoutDocked)
                            _buildFloatingFlyout(
                              kind,
                              canPin: flyoutDockLimit != null,
                            ),
                          WorkStatusOverlay(
                            showCollapsed:
                                isImmersive ||
                                WindowClass.of(context).isCompact,
                          ),
                          // host נסתר לתוספים שביקשו לרוץ ברקע עם עליית
                          // האפליקציה. הוא חי כל זמן שה-MainWindowScreen קיים,
                          // ולא תלוי במסך "כלים".
                          if (_duties.hostsPluginBackground)
                            const PluginBackgroundHost(),
                          ContextOverlayPanel(
                            isOpen:
                                _isReadingSettingsPanelOpen &&
                                (state.currentScreen == Screen.reading ||
                                    state.currentScreen == Screen.search),
                            onClose: _toggleReadingSettingsPanel,
                            deferChildBuildOnOpen: true,
                            preserveChildStateOnClose: true,
                            title: context.settingsText('הגדרות תצוגת הספרים'),
                            child: const Expanded(
                              child: ReadingSettingsPanel(),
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
        ),
      ),
    );

    // עוטפים את התוכן ב-Opacity: כל עוד הספר הפעיל לא נטען, התוכן נבנה ונטען
    // ברקע אך אינו נראה (opacity 0). כשהתוכן מוכן — _revealMainWindowOnce מסיר
    // את האוברליי וחושף את החלון.
    return Stack(
      children: [
        Opacity(
          opacity: _initialContentReady ? 1.0 : 0.0,
          child: IgnorePointer(
            ignoring: !_initialContentReady,
            // theme.changed גם כשהצפיפות מתהפכת עם גודל החלון, בלי שינוי
            // בהגדרות.
            child: AppDensityListener(
              onChanged: _onEffectiveDensityChanged,
              child: PlatformBrightnessListener(
                onChanged: _onPlatformBrightnessChanged,
                child: PluginFullscreenEventForwarder(
                  dispatch: PluginRuntimeDispatcher.instance.dispatchEvent,
                  child: content,
                ),
              ),
            ),
          ),
        ),
        if (_splashOverlayVisible)
          const Positioned.fill(child: _StartupSplashOverlay()),
      ],
    );
  }

  void _openIndexingSettings() {
    _settingsScreenController.openTab(SettingsTab.library);
    context.read<NavigationBloc>().add(const NavigateToScreen(Screen.settings));
  }

  Future<void> _openErrorLogFile() async {
    if (!await verifySaferModePassword(context)) return;
    ErrorLogFile.ensureExists();
    unawaited(openInFileManager(ErrorLogFile.resolvePath()));
  }

  int? _pageIndexForScreen(Screen screen) {
    switch (screen) {
      case Screen.library:
        return 0;
      case Screen.reading:
      case Screen.search:
        return 1;
      case Screen.settings:
        return 2;
      case Screen.find:
        return null;
    }
  }

  /// סוגר כל דיאלוג/תפריט פתוח מעל מסך הבית, כדי שחלוניות לא ייערמו זו על זו.
  bool _closeRootOverlayRoutes(BuildContext context) {
    var blocked = false;
    final navigator = Navigator.of(context, rootNavigator: true);
    if (navigator.canPop()) {
      navigator.popUntil((route) {
        blocked =
            !route.isFirst &&
            route.popDisposition == RoutePopDisposition.doNotPop;
        return route.isFirst || blocked;
      });
    }
    return !blocked;
  }

  /// פותח את דיאלוג החיפוש במסלול שעוקב אחרי `_isSearchOpen`, כדי שקיצור
  /// החיפוש לא יפתח דיאלוג שני מעליו.
  void openSearchDialog(SearchingTab existingTab) => _handleSearchTabOpen(
    context,
    closeIfOpen: false,
    existingTab: existingTab,
  );

  void _handleSearchTabOpen(
    BuildContext context, {
    bool closeIfOpen = true,
    SearchingTab? existingTab,
    bool forceDialog = false,
  }) {
    if (!forceDialog && !_isSearchOpen && _usesSidePanels) {
      if (closeIfOpen && _isSidePanelOpen && _sidePanel == _SidePanel.search) {
        _closeSidePanel();
      } else {
        _openSidePanel(_SidePanel.search, existingTab: existingTab);
      }
      return;
    }
    if (_isSearchOpen) {
      if (closeIfOpen) {
        Navigator.of(context).pop();
      }
      return;
    }

    if (!_closeRootOverlayRoutes(context)) return;
    final navigationBloc = context.read<NavigationBloc>();
    final focusRepository = FocusRepository.of(context);
    setState(() => _isSearchOpen = true);

    showDialogUntilTornDown(
      context: context,
      builder: (context) => SearchDialog(existingTab: existingTab),
    ).then((_) {
      if (!mounted) return;
      setState(() => _isSearchOpen = false);
      // Restore focus to the screen below (dialog restorer was already removed
      // by SearchDialog.dispose → unregisterActiveRestorer)
      focusRepository.scheduleRestore();
      final currentScreen = navigationBloc.state.currentScreen;
      if (currentScreen == Screen.reading || currentScreen == Screen.search) {
        _syncPageWithState();
      }
    });
  }

  /// [transparentBarrier] לסיור המודרך בלבד: הצעד מזרקר גם את פריט הניווט
  /// שמאחורי הדיאלוג, וההאפלה של הדיאלוג הייתה מכהה אותו.
  void _handleFindRefOpen(
    BuildContext context, {
    bool closeIfOpen = true,
    bool transparentBarrier = false,
  }) {
    if (!transparentBarrier && !_isFindRefOpen && _usesSidePanels) {
      if (closeIfOpen) {
        _toggleSidePanel(_SidePanel.find);
      } else {
        _openSidePanel(_SidePanel.find);
      }
      return;
    }
    if (_isFindRefOpen) {
      if (closeIfOpen) {
        Navigator.of(context).pop();
      }
      return;
    }

    if (!_closeRootOverlayRoutes(context)) return;
    final navigationBloc = context.read<NavigationBloc>();
    final focusRepository = FocusRepository.of(context);
    final tabsBloc = context.read<TabsBloc>();
    setState(() => _isFindRefOpen = true);
    // שדה האיתור לוקח את הפוקוס, ואזור הבחירה בספר מנקה את בחירתו כשהוא
    // מאבד פוקוס — שומרים אותה כמו במעבר למסך אחר (#6946). משחזרים רק מה
    // שנשמר כאן, כדי לא לצרוך בחירה שנשמרה במעבר למסך שממנו נפתח האיתור.
    final keptSelection =
        _readingScreenKey.currentState?.rememberSelectionBeforePageHide() ??
        false;

    showDialogUntilTornDown(
      context: context,
      barrierColor: transparentBarrier ? Colors.transparent : null,
      builder: (context) => FindRefDialog(),
    ).then((_) {
      if (!mounted) return;
      setState(() => _isFindRefOpen = false);
      final currentScreen = navigationBloc.state.currentScreen;
      final readerPage =
          currentScreen == Screen.reading || currentScreen == Screen.search;
      if (keptSelection && readerPage) {
        _readingScreenKey.currentState?.restoreSelectionAfterPageShow(
          tabsBloc.state.activePane,
        );
      }
      // Restore focus to the screen below (dialog restorer was already removed
      // by FindRefDialog.dispose → unregisterActiveRestorer)
      focusRepository.scheduleRestore();
      if (readerPage) {
        _syncPageWithState();
      }
    });
  }

  int _getSelectedIndex(Screen currentScreen) {
    // מיפוי מחדש של האינדקסים כיון שהסרנו את דף האיתור
    switch (currentScreen) {
      case Screen.library:
        return 0;
      case Screen.find:
        return -1; // לא נבחר
      case Screen.reading:
        return 2;
      case Screen.search:
        return 3;
      case Screen.settings:
        return _settingsNavIndex;
    }
  }

  int _getActiveNavigationIndex(Screen currentScreen) {
    if (_openSidePanelNavIndex case final index?) return index;
    if (_isFindRefOpen) {
      return 1;
    }
    if (_isSearchOpen) {
      return 3;
    }
    // "כלים" ו"הרחבות" אינם מסכים; הם מודגשים כל עוד המשגר שלהם פתוח.
    if (_isToolsLauncherOpen) {
      return _launcherSection == ToolsLauncherSection.extensions
          ? _extensionsNavIndex
          : _toolsNavIndex;
    }
    return _getSelectedIndex(currentScreen);
  }

  /// אינדקס נבחר ב-NavigationBar בפורטרט. תוספים מוצמדים-לסרגל מוזרקים
  /// בין "כלים" ל"הגדרות", ולכן אינדקס "הגדרות" זז ל-`_settingsNavIndex + N`.
  /// אם המשתמש על מסך הכלים ובחר לשונית של תוסף-מוצמד-לסרגל, מודגש
  /// פריט התוסף ולא "כלים".
  int _getBarSelectedIndex(
    Screen currentScreen,
    List<_PinnedToolNavItem> pinnedItems,
    String? activeToolId, {
    required bool hideTools,
  }) {
    final effectiveSettingsIdx = _effectiveSettingsNavIndex(hideTools);
    if (_openSidePanelNavIndex case final index?) return index;
    if (_isFindRefOpen) return 1;
    if (_isSearchOpen) return 3;
    final launcherIndex = _openLauncherBarIndex(hideTools: hideTools);
    if (launcherIndex != null) return launcherIndex;
    switch (currentScreen) {
      case Screen.library:
        return 0;
      case Screen.find:
        return -1;
      case Screen.reading:
      case Screen.search:
        // כלי פעיל בעיון מדגיש את הפריט המוצמד שלו, אם הוצמד לסרגל.
        if (activeToolId != null) {
          final idx = pinnedItems.indexWhere(
            (item) => item.toolId == activeToolId,
          );
          // הפריטים יושבים ישירות אחרי "כלים", ולכן position = settingsIndex + idx
          if (idx >= 0) return _effectiveSettingsNavIndex(hideTools) + idx;
        }
        return currentScreen == Screen.search ? 3 : 2;
      case Screen.settings:
        return effectiveSettingsIdx + pinnedItems.length;
    }
  }

  Future<void> _onBarNavTap(
    BuildContext context,
    int index,
    Screen currentScreen,
    List<_PinnedToolNavItem> pinnedItems, {
    required bool hideTools,
  }) async {
    final effectiveSettingsIdx = _effectiveSettingsNavIndex(hideTools);
    if (index < effectiveSettingsIdx) {
      await _onNavTap(
        context,
        _navIndexOfBarIndex(index, hideTools: hideTools),
        currentScreen,
      );
      return;
    }
    final pinnedEnd = effectiveSettingsIdx + pinnedItems.length;
    if (index < pinnedEnd) {
      _closeToolsLauncher();
      openToolTabById(
        context,
        pinnedItems[index - effectiveSettingsIdx].toolId,
      );
      return;
    }
    // האחרון — "הגדרות" שמופה ל-_navData[_settingsNavIndex]
    await _onNavTap(context, _settingsNavIndex, currentScreen);
  }

  Future<void> _onNavTap(
    BuildContext context,
    int index,
    Screen currentScreen,
  ) async {
    final item = _navData[index];
    // "כלים" ו"הרחבות" אינם מסכים אלא טוגל של המשגר; הבדיקה קודמת
    // ל-currentIndex, שלעולם אינו שווה לאינדקס שלהם.
    final screen = item.screen;
    if (screen == null) {
      _toggleToolsLauncher(
        index == _extensionsNavIndex
            ? ToolsLauncherSection.extensions
            : ToolsLauncherSection.tools,
      );
      return;
    }
    // מעבר מסך סוגר את פאנל הכלים — ה-scrim שלו מכסה רק את אזור התוכן, ולכן
    // בלי זה הוא נשאר צף מעל המסך החדש.
    if (shouldCloseToolsLauncherOnNavTap(index)) _closeToolsLauncher();
    if (screen == Screen.library && _toggleLibraryPanel()) return;
    if (screen != Screen.find && screen != Screen.search) _closeSidePanel();

    final currentIndex = _getSelectedIndex(currentScreen);
    if (index == currentIndex &&
        screen != Screen.search &&
        screen != Screen.find) {
      await _syncPageWithState();
      return;
    }

    if (screen == Screen.search) {
      _handleSearchTabOpen(context);
    } else if (screen == Screen.find) {
      _handleFindRefOpen(context);
    } else {
      context.read<NavigationBloc>().add(NavigateToScreen(screen));
    }
  }

  /// עמודת הניווט הצדדית (מצב רוחב): המסכים, "כלים", הכלים המוצמדים
  /// וההגדרות בתחתית.
  Widget _buildNavRail(
    BuildContext context,
    NavigationState state, {
    required bool compact,
  }) {
    final isCompactRail = compact;
    // הניווט הוא כרום, כמו הסרגל: עמודה וסרגל תחתון באותו צבע (q10 Q18 A).
    return Material(
      color: AppSurfaces.navPanelBackground(context),
      surfaceTintColor: Colors.transparent,
      child: BlocBuilder<PluginSystemBloc, PluginSystemState>(
        buildWhen: pinnedNavRailIdsChanged,
        builder: (context, pluginState) {
          final settingsState = context.select<SettingsBloc, SettingsState>(
            (b) => b.state,
          );
          final pinnedItems = _resolvePinnedItems(
            pluginState: pluginState,
            pinnedBuiltInIds: settingsState.builtInToolsPinnedToNavRail,
            hiddenBuiltInIds: settingsState.hiddenBuiltInToolIds,
            isOfflineMode: settingsState.isOfflineMode,
            builtInToolsOrder: settingsState.builtInToolsOrder,
          );
          return BlocBuilder<TabsBloc, TabsState>(
            buildWhen: (p, c) => _activeToolIdOf(p) != _activeToolIdOf(c),
            builder: (context, tabsState) {
              final activeToolId = _activeToolIdOf(tabsState);
              final hideTools = _isAllToolsHidden(settingsState, pluginState);
              final isReaderScreen =
                  state.currentScreen == Screen.reading ||
                  state.currentScreen == Screen.search;
              final activePinnedIndex = isReaderScreen && activeToolId != null
                  ? pinnedItems.indexWhere((it) => it.toolId == activeToolId)
                  : -1;
              // "כלים" או "הרחבות" מודגש כל עוד המשגר שלו פתוח
              final isToolsSelected =
                  !hideTools &&
                  _isToolsLauncherOpen &&
                  _launcherSection == ToolsLauncherSection.tools;
              final isExtensionsSelected =
                  _isToolsLauncherOpen &&
                  _launcherSection == ToolsLauncherSection.extensions;
              final topItems = <Widget>[
                for (int i = 0; i < _toolsNavIndex; i++)
                  _buildNavRailItem(
                    context,
                    i,
                    state.currentScreen,
                    compact: isCompactRail,
                  ),
                if (!hideTools)
                  _buildNavRailItem(
                    context,
                    _toolsNavIndex,
                    state.currentScreen,
                    selectedOverride: isToolsSelected,
                    compact: isCompactRail,
                  ),
                _buildNavRailItem(
                  context,
                  _extensionsNavIndex,
                  state.currentScreen,
                  selectedOverride: isExtensionsSelected,
                  compact: isCompactRail,
                ),
                for (int i = 0; i < pinnedItems.length; i++)
                  _buildPinnedItemNavRailItem(
                    context,
                    pinnedItems[i],
                    isSelected: activePinnedIndex == i,
                    compact: isCompactRail,
                  ),
              ];
              return NavRailColumn(
                items: topItems,
                bottomItem: _buildNavRailItem(
                  context,
                  _settingsNavIndex,
                  state.currentScreen,
                  compact: isCompactRail,
                ),
              );
            },
          );
        },
      ),
    );
  }

  /// סרגל הניווט התחתון (מצב גובה), עם אותם יעדים כמו העמודה.
  Widget _buildBottomNavBar(NavigationState state) =>
      BlocBuilder<PluginSystemBloc, PluginSystemState>(
        buildWhen: pinnedNavRailIdsChanged,
        builder: (context, pluginState) {
          final settingsState = context.select<SettingsBloc, SettingsState>(
            (b) => b.state,
          );
          final pinnedItems = _resolvePinnedItems(
            pluginState: pluginState,
            pinnedBuiltInIds: settingsState.builtInToolsPinnedToNavRail,
            hiddenBuiltInIds: settingsState.hiddenBuiltInToolIds,
            isOfflineMode: settingsState.isOfflineMode,
            builtInToolsOrder: settingsState.builtInToolsOrder,
          );
          final hideTools = _isAllToolsHidden(settingsState, pluginState);
          return BlocBuilder<TabsBloc, TabsState>(
            buildWhen: (p, c) => _activeToolIdOf(p) != _activeToolIdOf(c),
            builder: (context, tabsState) {
              final activeToolId = _activeToolIdOf(tabsState);
              final destinations = _buildBarDestinations(
                pinnedItems,
                hideTools: hideTools,
              );
              return LayoutBuilder(
                builder: (context, constraints) => NavigationBar(
                  // צבע הסרגל, כמו עמודת הניווט במחשב (q10 Q18 A).
                  backgroundColor: AppSurfaces.navPanelBackground(context),
                  surfaceTintColor: Colors.transparent,
                  // תווית לכל יעד; רק כשהתווית הארוכה לא נכנסת ברוחב של יעד,
                  // תווית רק לנבחר (review-r3, q-bottom-bar).
                  labelBehavior: BottomNavLabels.behaviorFor(
                    context,
                    barWidth: constraints.maxWidth,
                    labels: [for (final d in destinations) d.label],
                  ),
                  destinations: destinations,
                  selectedIndex: _getBarSelectedIndex(
                    state.currentScreen,
                    pinnedItems,
                    activeToolId,
                    hideTools: hideTools,
                  ),
                  onDestinationSelected: (index) async {
                    await _onBarNavTap(
                      context,
                      index,
                      state.currentScreen,
                      pinnedItems,
                      hideTools: hideTools,
                    );
                  },
                ),
              );
            },
          );
        },
      );

  Widget _buildNavRailItem(
    BuildContext context,
    int index,
    Screen currentScreen, {
    bool? selectedOverride,
    bool compact = false,
  }) {
    final item = _navData[index];
    final isSelected =
        selectedOverride ?? (_getActiveNavigationIndex(currentScreen) == index);
    final shortcutKey = item.shortcutKey;
    final shortcut = shortcutKey == null
        ? ''
        : ShortcutValidator.getShortcutValue(shortcutKey) ?? '';
    // פעולה שהמשתמש ביטל את הקיצור שלה — בלי tooltip ריק.
    final tooltip = shortcut.isEmpty
        ? null
        : ShortcutHelper.formatShortcutForDisplay(shortcut);

    final step = _tourCubit.state.currentStep;
    final isTourHighlighted = _isTourNavigationItemHighlighted(
      step,
      index,
      currentScreen,
    );
    return NavRailItem(
      icon: item.icon,
      iconFilled: item.iconFilled,
      label: context.settingsText(item.label),
      isSelected: isSelected,
      onTap: () => _onNavTap(context, index, currentScreen),
      tooltip: tooltip,
      tourTargetKey: _windowKeys.tour.mainNavigation[index],
      tourItemKey: _windowKeys.tour.mainNavigationItems[index],
      isTourHighlighted: isTourHighlighted,
      compact: compact,
    );
  }

  Widget _buildPinnedItemNavRailItem(
    BuildContext context,
    _PinnedToolNavItem item, {
    bool isSelected = false,
    bool compact = false,
  }) {
    return NavRailItem(
      icon: item.icon,
      iconFilled: item.icon,
      imageAsset: item.imageAsset,
      label: item.label,
      isSelected: isSelected,
      onTap: () {
        // הכלי נפתח בעיון גם כשזה המסך הנוכחי, ואז אין שינוי מסך שיסגור את
        // פאנל הכלים — לכן הסגירה מפורשת, כמו במסלול ה-NavigationBar.
        _closeToolsLauncher();
        openToolTabById(context, item.toolId);
      },
      compact: compact,
    );
  }

  bool _isTourNavigationItemHighlighted(
    TourStep? step,
    int index,
    Screen currentScreen,
  ) {
    if (step == null) {
      return false;
    }
    if (step.area == TourSpotlightArea.navigation &&
        index == _getActiveNavigationIndex(currentScreen)) {
      return true;
    }

    if (step.id == 'tools') return index == _toolsNavIndex;
    final targetScreen = _tourNavigationScreenForStep(step);
    return targetScreen != null && _navData[index].screen == targetScreen;
  }

  Screen? _tourNavigationScreenForStep(TourStep step) {
    return switch (step.id) {
      'find_ref' => Screen.find,
      'advanced_search' => Screen.search,
      'settings' => Screen.settings,
      'library' => Screen.library,
      _ => null,
    };
  }
}

/// מסך הפתיחה בזמן עליית התוכנה (החלון מוסתר עד החשיפה): מוצג עד שתוכן הטאב
/// הפעיל נטען. הרקע אטום בכוונה — סצנה שקופה מייצרת פריימים ריקים, ופריים ריק
/// בזמן resize משכלף את ה-surface בגלל באג מנוע (flutter#187922).
class _StartupSplashOverlay extends StatelessWidget {
  const _StartupSplashOverlay();

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: Theme.of(context).scaffoldBackgroundColor,
      child: const SplashIcon(),
    );
  }
}

class KeepAlivePage extends StatefulWidget {
  final Widget child;

  const KeepAlivePage({super.key, required this.child});

  @override
  State<KeepAlivePage> createState() => _KeepAlivePageState();
}

class _KeepAlivePageState extends State<KeepAlivePage>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return widget.child;
  }
}

/// עוטף את ה-UI הראשי לטיפול ב-edge-to-edge שנכפה ב-Android 15+ (targetSdk 35+):
/// קובע את ניגודיות אייקוני המערכת לפי בהירות ערכת הנושא, וצובע את האזורים
/// שמאחורי פסי המערכת (שורת הסטטוס למעלה, סרגל הניווט למטה/בצדדים) בצבע הסרגל
/// הצמוד אליהם — [topColor] לשורת הסטטוס ו-[bottomColor] לשאר — כדי שלא ייחשף
/// רקע החלון הנייטיב ולא ייווצר תפר ויזואלי עם הסרגלים שבתוך האפליקציה.
class _EdgeToEdgeShell extends StatelessWidget {
  const _EdgeToEdgeShell({
    required this.topColor,
    required this.bottomColor,
    required this.child,
  });

  final Color topColor;
  final Color bottomColor;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final iconBrightness = isDark ? Brightness.light : Brightness.dark;
    final topInset = MediaQuery.paddingOf(context).top;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: iconBrightness,
        statusBarBrightness: isDark ? Brightness.dark : Brightness.light,
        systemNavigationBarColor: Colors.transparent,
        systemNavigationBarIconBrightness: iconBrightness,
      ),
      child: ColoredBox(
        color: bottomColor,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // אזור שורת הסטטוס נצבע ידנית (SafeArea למטה מבטל את ה-top שלו) כדי
            // שצבעו יוכל להתאים ל-CustomTitleBar שמתחתיו ולא ל-bottomColor.
            SizedBox(
              height: topInset,
              child: ColoredBox(color: topColor),
            ),
            Expanded(child: SafeArea(top: false, child: child)),
          ],
        ),
      ),
    );
  }
}
