import 'dart:async';

import 'package:otzaria/navigation/title_bar_flyout_controller.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:otzaria/core/windowing/app_window_keys.dart';
import 'package:otzaria/core/focus_repository.dart';
import 'package:otzaria/core/windowing/runner_window_channel.dart';
import 'package:otzaria/core/windowing/window_opener.dart';
import 'package:otzaria/core/windowing/device_chrome.dart';
import 'package:otzaria/core/windowing/window_fullscreen_cubit.dart';
import 'package:otzaria/navigation/bloc/navigation_bloc.dart';
import 'package:otzaria/navigation/bloc/navigation_event.dart';
import 'package:otzaria/navigation/bloc/navigation_state.dart';
import 'package:otzaria/navigation/view/main_window_screen.dart';
import 'package:otzaria/navigation/view/tab_search_menu.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_event.dart';
import 'package:otzaria/tabs/models/combined_tab.dart';
import 'package:otzaria/navigation/view/tab_context_menu.dart';
import 'package:otzaria/tabs/models/commentators_tab.dart';
import 'package:otzaria/tools/tools_launcher_controller.dart';
import 'package:otzaria/tabs/models/pdf_commentators_tab.dart';
import 'package:otzaria/tabs/models/pdf_tab.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/models/books.dart' show TextBook;
import 'package:otzaria/text_book/bloc/text_book_event.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/search/view/search_dialog.dart';
import 'package:otzaria/app_report/view/app_report_dialog.dart';
import 'package:otzaria/bookmarks/view/bookmark_screen.dart';
import 'package:otzaria/bookmarks/view/save_group_bookmark_dialog.dart';
import 'package:otzaria/history/view/history_screen.dart';
import 'package:otzaria/workspaces/view/workspace_switcher_dialog.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/shortcuts/dynamic/dynamic_shortcut_dispatcher.dart';
import 'package:otzaria/shortcuts/dynamic/dynamic_shortcut_registry.dart';
import 'package:otzaria/shortcuts/shortcut_helper.dart';
import 'package:otzaria/shortcuts/shortcut_validator.dart';
import 'package:otzaria/utils/ui/fullscreen_helper.dart';
import 'package:otzaria/settings/settings_exports.dart';
import 'package:otzaria/plugins/services/plugin_runtime_dispatcher.dart';
import 'package:otzaria/widgets/misc/middle_click_autoscroll.dart';
import 'package:otzaria/widgets/text/rtl_selection_shortcuts.dart';
import 'package:otzaria/widgets/dialogs/dialog_teardown.dart';

class KeyboardShortcuts extends StatefulWidget {
  final Widget child;
  final VoidCallback onFindRefRequested;

  /// פתיחת/סגירת דיאלוג חיפוש חדש דרך MainWindowScreen (מעקב `_isSearchOpen`).
  final VoidCallback? onNewSearchRequested;

  /// מחזיר true כשהספרייה נפתחה כחלונית, ואז אין מעבר למסך הספרייה.
  final bool Function()? onLibraryRequested;
  final VoidCallback? onAdvancedSearchRequested;

  /// בוחר את לשונית ההגדרות שתוצג במעבר למסך ההגדרות.
  final SettingsScreenController? settingsController;

  const KeyboardShortcuts({
    super.key,
    required this.child,
    required this.onFindRefRequested,
    this.onNewSearchRequested,
    this.onLibraryRequested,
    this.onAdvancedSearchRequested,
    this.settingsController,
  });

  /// מפעיל קיצור מוגדר לפני ברירת מחדל של הקורא.
  static bool handleConfiguredShortcut(BuildContext context, KeyEvent event) {
    final state = context.findAncestorStateOfType<_KeyboardShortcutsState>();
    if (state == null || !state._isActiveWindow || !state._isReadingScreen) {
      return false;
    }
    final result = state._handleKeyEvent(
      event,
      state.context.read<SettingsBloc>().state.shortcuts,
      includeFixedShortcuts: false,
    );
    return result == KeyEventResult.handled;
  }

  @override
  State<KeyboardShortcuts> createState() => _KeyboardShortcutsState();
}

class _KeyboardShortcutsState extends State<KeyboardShortcuts> {
  late final FocusScopeNode _shortcutFocusScopeNode;

  /// המקש שהפעיל קיצור מוקדם; החזרות שלו לא יגיעו לעץ הפוקוס.
  PhysicalKeyboardKey? _earlyShortcutKey;

  /// החץ שהפעיל קיצור מתוך עץ הפוקוס; החזרות שלו לא יעבירו פוקוס.
  PhysicalKeyboardKey? _arrowShortcutKey;

  @override
  void initState() {
    super.initState();
    _shortcutFocusScopeNode = FocusScopeNode(
      debugLabel: 'global_keyboard_shortcuts',
      skipTraversal: true,
    );
    // late handler רץ אחרי עץ הפוקוס כולו ורק אם האירוע לא טופל, ולכן הקיצורים
    // פועלים גם כשדיאלוג (route נפרד ב-Overlay) מחזיק את הפוקוס.
    FocusManager.instance.addLateKeyEventHandler(_handleLateKeyEvent);
    // קיצורים דינמיים וקיצורי היסטוריה נבדקים לפני עץ הפוקוס.
    FocusManager.instance.addEarlyKeyEventHandler(_handleEarlyKeyEvent);
  }

  @override
  void dispose() {
    FocusManager.instance.removeLateKeyEventHandler(_handleLateKeyEvent);
    FocusManager.instance.removeEarlyKeyEventHandler(_handleEarlyKeyEvent);
    _shortcutFocusScopeNode.dispose();
    super.dispose();
  }

  /// FocusManager אחד לכל החלונות ב-isolate: כל מקש מגיע ל-handlers של כולם,
  /// ולכן רק החלון הפעיל מבצע קיצורים.
  bool get _isActiveWindow => mounted && AppWindowKeys.isActiveWindow(context);

  KeyEventResult _handleLateKeyEvent(KeyEvent event) {
    if (!_isActiveWindow) return KeyEventResult.ignored;
    final focusContext = FocusManager.instance.primaryFocus?.context;
    final route = focusContext == null ? null : ModalRoute.of(focusContext);
    if (route != null &&
        !route.isFirst &&
        route.popDisposition == RoutePopDisposition.doNotPop) {
      // תו שמסומן handled לא נכנס לשדה ב-Windows; חוסמים רק קיצורים.
      final editing = ShortcutHelper.shouldIgnoreWhileEditing(
        event,
        preserveModifiedText: true,
      );
      return editing ? KeyEventResult.ignored : KeyEventResult.handled;
    }
    return _handleKeyEvent(event, context.read<SettingsBloc>().state.shortcuts);
  }

  /// חץ בלי מקש צירוף, ומקש ששוחרר מאזור הקריאה, נבלעים בהעברת הפוקוס ובאזורי
  /// הבחירה לפני ה-late handler, ולכן קיצור שהוקצה להם מופעל כאן.
  KeyEventResult _handleScopedKeyEvent(FocusNode _, KeyEvent event) {
    if (event is KeyRepeatEvent && event.physicalKey == _arrowShortcutKey) {
      return KeyEventResult.handled;
    }
    if (event is! KeyRepeatEvent) _arrowShortcutKey = null;
    final keyboard = HardwareKeyboard.instance;
    if (event is! KeyDownEvent || !_isActiveWindow) {
      return KeyEventResult.ignored;
    }
    // בקורא טקסט במסך מלא, Escape מגיע לכאן לפני ה-DismissIntent של WidgetsApp.
    if (const SingleActivator(LogicalKeyboardKey.escape).accepts(
          event,
          keyboard,
        ) &&
        defaultTargetPlatform != TargetPlatform.android &&
        defaultTargetPlatform != TargetPlatform.iOS &&
        _isReadingScreen &&
        context.read<WindowFullscreenCubit?>()?.state == true &&
        context.read<TabsBloc>().state.activePane is TextBookTab) {
      return _handleKeyEvent(
        event,
        context.read<SettingsBloc>().state.shortcuts,
      );
    }
    if (ShortcutHelper.isEditingText ||
        !(_focusArrows.any((arrow) => arrow.accepts(event, keyboard)) ||
            (ShortcutValidator.isReleasedReaderKey(event) &&
                !hasFocusedSelectableRegionSelection()))) {
      return KeyEventResult.ignored;
    }
    final result = _handleKeyEvent(
      event,
      context.read<SettingsBloc>().state.shortcuts,
    );
    _arrowShortcutKey = result == KeyEventResult.handled
        ? event.physicalKey
        : null;
    return result;
  }

  /// החיצים ש-WidgetsApp ממפה להעברת פוקוס.
  static const _focusArrows = [
    SingleActivator(LogicalKeyboardKey.arrowLeft),
    SingleActivator(LogicalKeyboardKey.arrowRight),
    SingleActivator(LogicalKeyboardKey.arrowUp),
    SingleActivator(LogicalKeyboardKey.arrowDown),
  ];

  /// בעריכת טקסט השדה קודם, והקיצור הדינמי נבדק רק ב-late handler.
  KeyEventResult _handleEarlyKeyEvent(KeyEvent event) {
    if (!_isActiveWindow) return KeyEventResult.ignored;
    if (event is KeyRepeatEvent && event.physicalKey == _earlyShortcutKey) {
      return KeyEventResult.handled;
    }
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    _earlyShortcutKey = null;
    if (ShortcutHelper.isEditingText) return KeyEventResult.ignored;
    if (_handleDynamicShortcut(event) == KeyEventResult.handled ||
        _handleTextLocationHistoryShortcut(event) == KeyEventResult.handled) {
      _earlyShortcutKey = event.physicalKey;
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  // אזור הבחירה יכול לטפל במקש לפני ה-late handler, גם בקיצור מותאם.
  KeyEventResult _handleTextLocationHistoryShortcut(KeyEvent event) {
    if (!_isReadingScreen) return KeyEventResult.ignored;
    final pane = context.read<TabsBloc>().state.activePane;
    if (pane is! TextBookTab) return KeyEventResult.ignored;
    final shortcutSettings = context.read<SettingsBloc>().state.shortcuts;
    String shortcutOf(String key) =>
        shortcutSettings[key] ?? ShortcutValidator.defaultShortcuts[key] ?? '';
    if (ShortcutHelper.matchesShortcut(
      event,
      shortcutOf(ShortcutValidator.previousPdfLocationKey),
    )) {
      unawaited(pane.lines.goBack());
      return KeyEventResult.handled;
    }
    if (ShortcutHelper.matchesShortcut(
      event,
      shortcutOf(ShortcutValidator.nextPdfLocationKey),
    )) {
      unawaited(pane.lines.goForward());
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  /// קיצור דינמי של המשתמש על כרטיסיית טקסט במסך העיון; null — לא חל כאן.
  KeyEventResult? _handleDynamicShortcut(KeyEvent event) {
    final shortcut = DynamicShortcutRegistry.instance.match(event);
    if (shortcut == null || !_isReadingScreen) return null;
    final tab = context.read<TabsBloc>().state.currentTab;
    if (tab is! TextBookTab) return null;
    return DynamicShortcutDispatcher.run(shortcut, tab)
        ? KeyEventResult.handled
        : KeyEventResult.ignored;
  }

  /// מסך העיון או החיפוש (אותו עמוד טאבים), בלי דיאלוג/תפריט פתוח מעליו.
  bool get _isReadingScreen {
    final screen = context.read<NavigationBloc>().state.currentScreen;
    return !(Navigator.maybeOf(context, rootNavigator: true)?.canPop() ??
            false) &&
        (screen == Screen.reading || screen == Screen.search);
  }

  /// ממפה מקש ספרה (שורת המספרים או הספרון) ל-1..9. מחזיר null לכל מקש אחר.
  /// אפס לא נכלל בכוונה — Ctrl+0 שמור לאיפוס גודל טקסט.
  static int? _tabDigitForKey(LogicalKeyboardKey key) =>
      _tabDigitKeys[key.keyId];

  // ממופה לפי keyId (פרימיטיב) כי LogicalKeyboardKey דורס את == ולא יכול
  // לשמש מפתח במפת const.
  static final Map<int, int> _tabDigitKeys = {
    LogicalKeyboardKey.digit1.keyId: 1,
    LogicalKeyboardKey.digit2.keyId: 2,
    LogicalKeyboardKey.digit3.keyId: 3,
    LogicalKeyboardKey.digit4.keyId: 4,
    LogicalKeyboardKey.digit5.keyId: 5,
    LogicalKeyboardKey.digit6.keyId: 6,
    LogicalKeyboardKey.digit7.keyId: 7,
    LogicalKeyboardKey.digit8.keyId: 8,
    LogicalKeyboardKey.digit9.keyId: 9,
    LogicalKeyboardKey.numpad1.keyId: 1,
    LogicalKeyboardKey.numpad2.keyId: 2,
    LogicalKeyboardKey.numpad3.keyId: 3,
    LogicalKeyboardKey.numpad4.keyId: 4,
    LogicalKeyboardKey.numpad5.keyId: 5,
    LogicalKeyboardKey.numpad6.keyId: 6,
    LogicalKeyboardKey.numpad7.keyId: 7,
    LogicalKeyboardKey.numpad8.keyId: 8,
    LogicalKeyboardKey.numpad9.keyId: 9,
  };

  /// מטפל באירועי מקלדת ברמה הגלובלית - עובד גם כשיש TextField עם focus
  KeyEventResult _handleKeyEvent(
    KeyEvent event,
    Map<String, String> shortcutSettings, {
    bool includeFixedShortcuts = true,
  }) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;

    if (ShortcutHelper.shouldIgnoreWhileEditing(event)) {
      return KeyEventResult.ignored;
    }

    // קריאת ערכי הקיצורים מההגדרות. ברירת המחדל נלקחת מהמקור הקנוני היחיד
    // (`ShortcutValidator.defaultShortcuts`) ולא משוכפלת כאן.
    String shortcutOf(String key) =>
        shortcutSettings[key] ?? ShortcutValidator.defaultShortcuts[key] ?? '';

    final libraryShortcut = shortcutOf('key-shortcut-open-library-browser');
    final findRefShortcut = shortcutOf('key-shortcut-open-find-ref');
    final closeTabShortcut = shortcutOf('key-shortcut-close-tab');
    final closeAllTabsShortcut = shortcutOf('key-shortcut-close-all-tabs');
    final restoreClosedTabShortcut = shortcutOf(
      'key-shortcut-restore-closed-tab',
    );
    final lastViewedTabShortcut = shortcutOf(
      ShortcutValidator.lastViewedTabKey,
    );
    final searchTabsShortcut = shortcutOf('key-shortcut-search-tabs');
    final readingScreenShortcut = shortcutOf(
      'key-shortcut-open-reading-screen',
    );
    final newSearchShortcut = shortcutOf('key-shortcut-open-new-search');
    final advancedSearchShortcut = shortcutOf(
      ShortcutValidator.openAdvancedSearchKey,
    );
    final appReportShortcut = shortcutOf(ShortcutValidator.openAppReportKey);
    final settingsShortcut = shortcutOf('key-shortcut-open-settings');
    final shortcutsListShortcut = shortcutOf(
      ShortcutValidator.openShortcutsListKey,
    );
    final moreShortcut = shortcutOf('key-shortcut-open-more');
    final bookmarksShortcut = shortcutOf('key-shortcut-open-bookmarks');
    final historyShortcut = shortcutOf('key-shortcut-open-history');
    final workspaceShortcut = shortcutOf('key-shortcut-switch-workspace');
    final newWindowShortcut = shortcutOf(ShortcutValidator.openNewWindowKey);
    final toggleNavPaneShortcut = shortcutOf('key-shortcut-toggle-nav-pane');
    final toggleCommentatorsPaneShortcut = shortcutOf(
      'key-shortcut-toggle-commentators-pane',
    );
    final openCommentatorsTabShortcut = shortcutOf(
      'key-shortcut-open-commentators-tab',
    );
    final togglePdfViewShortcut = shortcutOf('key-shortcut-toggle-pdf-view');
    final prevSegmentShortcut = shortcutOf('key-shortcut-prev-segment');
    final nextSegmentShortcut = shortcutOf('key-shortcut-next-segment');
    final prevTocShortcut = shortcutOf('key-shortcut-prev-toc');
    final nextTocShortcut = shortcutOf('key-shortcut-next-toc');

    // דיאלוג/תפריט פתוח = route מעל מסך הבית ב-root Navigator. קיצורי ניווט
    // סוגרים אותו לפני המעבר; קיצורי טאבים מנוטרלים כדי לא לפעול על מסך שברקע.
    final rootNavigator = Navigator.maybeOf(context, rootNavigator: true);
    bool closeOverlayRoutes() {
      var blocked = false;
      if (rootNavigator?.canPop() ?? false) {
        rootNavigator!.popUntil((route) {
          blocked =
              !route.isFirst &&
              route.popDisposition == RoutePopDisposition.doNotPop;
          return route.isFirst || blocked;
        });
      }
      return !blocked;
    }

    final isReadingScreen = _isReadingScreen;

    if (isReadingScreen &&
        context.read<TabsBloc>().state.currentTab is PdfBookTab) {
      for (final entry in ShortcutValidator.pluginShortcuts.entries) {
        final target = entry.value;
        final shortcut = ShortcutValidator.getShortcutValue(entry.key) ?? '';
        if (target.contextMenuItemId == null &&
            target.command != null &&
            shortcut.isNotEmpty &&
            ShortcutHelper.matchesShortcut(event, shortcut)) {
          unawaited(
            PluginRuntimeDispatcher.instance.dispatchEventToPlugin(
              target.pluginId,
              'app.command',
              {'command': target.command, 'shortcutId': target.shortcutId},
              preferBackground: true,
              viewId: View.of(context).viewId,
              windowKeys: AppWindowKeys.of(context),
            ),
          );
          return KeyEventResult.handled;
        }
      }
    }

    // פתח/סגור חלונית ניווט. אם הטאב הפעיל אינו ספר — מחזירים `ignored`
    // כדי לא לבלוע את הקיצור (כך מנוע ה-shortcut יכול להמשיך הלאה במקום
    // להציג למשתמש "כלום קרה" שקטה).
    if (isReadingScreen &&
        ShortcutHelper.matchesShortcut(event, toggleNavPaneShortcut)) {
      final tab = context.read<TabsBloc>().state.currentTab;
      if (tab is TextBookTab) {
        final state = tab.bloc.state;
        if (state is TextBookLoaded) {
          tab.bloc.add(ToggleLeftPane(!state.showLeftPane));
        }
        return KeyEventResult.handled;
      }
      if (tab is PdfBookTab) {
        tab.toggleNavPaneNotifier.value++;
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }

    // פתח/סגור חלונית מפרשים — פועל גם ב-TextBookTab וגם ב-PdfBookTab
    // (תיקון לבאג שב-PR המקורי שבלע את האירוע ב-PDF בלי השפעה).
    if (isReadingScreen &&
        ShortcutHelper.matchesShortcut(event, toggleCommentatorsPaneShortcut)) {
      final tab = context.read<TabsBloc>().state.currentTab;
      if (tab is TextBookTab) {
        tab.toggleCommentatorsPaneNotifier.value++;
        return KeyEventResult.handled;
      }
      if (tab is PdfBookTab) {
        tab.toggleCommentatorsPaneNotifier.value++;
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }

    // החלפת מצב תצוגה PDF→טקסט. הכיוון ההפוך מטופל במסך ספר הטקסט עצמו,
    // שה-Focus שלו עוטף את כל המסך.
    if (isReadingScreen &&
        togglePdfViewShortcut.isNotEmpty &&
        ShortcutHelper.matchesShortcut(event, togglePdfViewShortcut)) {
      final tab = context.read<TabsBloc>().state.currentTab;
      if (tab is PdfBookTab) {
        tab.toggleTextViewNotifier.value++;
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }

    // פתיחת כרטיסיית מפרשים נפרדת מהטאב הנוכחי
    if (isReadingScreen &&
        openCommentatorsTabShortcut.isNotEmpty &&
        ShortcutHelper.matchesShortcut(event, openCommentatorsTabShortcut)) {
      final tabsBloc = context.read<TabsBloc>();
      final tab = tabsBloc.state.currentTab;
      if (tab is TextBookTab) {
        tabsBloc.add(
          AddTab(CommentatorsTab(sourceTab: tab), insertAdjacent: true),
        );
        return KeyEventResult.handled;
      }
      if (tab is PdfBookTab) {
        unawaited(
          DataRepository.instance.librarySnapshotForRefresh().then((library) {
            if (mounted &&
                identical(tabsBloc.state.currentTab, tab) &&
                library?.getCompanionBook(tab.book, TextBook) != null) {
              tabsBloc.add(
                AddTab(PdfCommentatorsTab.of(tab), insertAdjacent: true),
              );
            }
          }),
        );
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }

    // ניווט קטע/דף-פרק בספר טקסט — מגלגל את ה-notifier המתאים בטאב, שהמסך
    // מאזין לו ומבצע בדיוק את אותו ניווט כמו לחיצה על הכפתור. רלוונטי רק
    // ל-TextBookTab; במסכים אחרים מחזירים `ignored` כדי לא לבלוע את הקיצור.
    final navTab = context.read<TabsBloc>().state.currentTab;
    if (isReadingScreen && navTab is TextBookTab) {
      ValueNotifier<int>? navNotifier;
      if (ShortcutHelper.matchesShortcut(event, prevSegmentShortcut)) {
        navNotifier = navTab.navPreviousSegmentNotifier;
      } else if (ShortcutHelper.matchesShortcut(event, nextSegmentShortcut)) {
        navNotifier = navTab.navNextSegmentNotifier;
      } else if (ShortcutHelper.matchesShortcut(event, prevTocShortcut)) {
        navNotifier = navTab.navPreviousTocNotifier;
      } else if (ShortcutHelper.matchesShortcut(event, nextTocShortcut)) {
        navNotifier = navTab.navNextTocNotifier;
      }
      if (navNotifier != null) {
        navNotifier.value++;
        return KeyEventResult.handled;
      }
    }

    if (ShortcutHelper.matchesShortcut(event, libraryShortcut)) {
      final onLibrary = widget.onLibraryRequested;
      if (onLibrary != null && onLibrary()) return KeyEventResult.handled;
      if (!closeOverlayRoutes()) return KeyEventResult.handled;
      context.read<NavigationBloc>().add(
        const NavigateToScreen(Screen.library),
      );
      context.read<FocusRepository>().requestLibrarySearchFocus(
        selectAll: true,
      );
      return KeyEventResult.handled;
    }

    // בית הספרייה (אופציונלי, ללא ברירת מחדל) — מעבר לספרייה והפעלת פעולת
    // הבית שלה, כמו לחיצה על כפתור הבית.
    final libraryHomeShortcut = shortcutOf(
      ShortcutValidator.openLibraryHomeKey,
    );
    if (libraryHomeShortcut.isNotEmpty &&
        ShortcutHelper.matchesShortcut(event, libraryHomeShortcut)) {
      if (!closeOverlayRoutes()) return KeyEventResult.handled;
      context.read<NavigationBloc>().add(
        const NavigateToScreen(Screen.library),
      );
      context.read<FocusRepository>().requestLibraryHome();
      return KeyEventResult.handled;
    }

    // איתור
    if (ShortcutHelper.matchesShortcut(event, findRefShortcut)) {
      widget.onFindRefRequested();
      return KeyEventResult.handled;
    }

    // סגור טאב
    if (isReadingScreen &&
        ShortcutHelper.matchesShortcut(event, closeTabShortcut)) {
      final tabsBloc = context.read<TabsBloc>();
      // הקיצור סוגר את כל הבחירה המרובה כשהכרטיסיה הפעילה חלק ממנה.
      final closeGroup = tabsBloc.state.currentCloseGroup;
      // בטאב מפוצל (שאינו חלק מבחירה מרובה) נסגרת רק החלונית הפעילה.
      if (closeGroup.length <= 1 && tabsBloc.state.currentTab is CombinedTab) {
        final pane = tabsBloc.state.activePane;
        if (pane != null) {
          closePaneWithHistory(context, pane);
          return KeyEventResult.handled;
        }
      }
      if (closeGroup.length > 1) {
        closeSelectedTabsWithHistory(context);
      } else if (closeGroup.isNotEmpty) {
        closeTabWithHistory(context, closeGroup.first);
      }
      return KeyEventResult.handled;
    }

    // סגור כל הטאבים
    if (isReadingScreen &&
        ShortcutHelper.matchesShortcut(event, closeAllTabsShortcut)) {
      closeAllTabsWithHistory(context);
      return KeyEventResult.handled;
    }

    if (isReadingScreen &&
        lastViewedTabShortcut.isNotEmpty &&
        ShortcutHelper.matchesShortcut(event, lastViewedTabShortcut)) {
      context.read<TabsBloc>().add(NavigateToLastViewedTab());
      return KeyEventResult.handled;
    }

    // שחזור כרטיסייה או חלון זמין מכל מסך ומחזיר למסך העיון.
    if (ShortcutHelper.matchesShortcut(event, restoreClosedTabShortcut)) {
      // כמו בדפדפן: קודם כרטיסיה שנסגרה, ורק אם אין כזו — חלון שנסגר.
      // הסדר חשוב, כי הכרטיסיה היא הפעולה השכיחה בהרבה.
      final tabsBloc = context.read<TabsBloc>();
      if (tabsBloc.hasRecentlyClosedTabs) {
        tabsBloc.add(const RestoreLastClosedTab());
        if (!isReadingScreen) {
          context.read<NavigationBloc>().add(
            const NavigateToScreen(Screen.reading),
          );
        }
      } else {
        unawaited(WindowOpener.current.restoreLastClosedWindow());
      }
      return KeyEventResult.handled;
    }

    // החלונית עצמה היא route פתוח ולכן isReadingScreen שקרי; הקיצור צריך לסגור אותה.
    if ((isReadingScreen || isTabSearchMenuOnTop(context)) &&
        ShortcutHelper.matchesShortcut(event, searchTabsShortcut)) {
      showTabSearchMenu(context);
      return KeyEventResult.handled;
    }

    // עיון
    if (ShortcutHelper.matchesShortcut(event, readingScreenShortcut)) {
      if (!closeOverlayRoutes()) return KeyEventResult.handled;
      context.read<NavigationBloc>().add(
        const NavigateToScreen(Screen.reading),
      );
      return KeyEventResult.handled;
    }

    // חיפוש חדש
    if (ShortcutHelper.matchesShortcut(event, newSearchShortcut)) {
      final onNewSearch = widget.onNewSearchRequested;
      if (onNewSearch != null) {
        onNewSearch();
      } else {
        if (!closeOverlayRoutes()) return KeyEventResult.handled;
        showDialogUntilTornDown(
          context: context,
          builder: (context) => const SearchDialog(existingTab: null),
        );
      }
      return KeyEventResult.handled;
    }

    if (advancedSearchShortcut.isNotEmpty &&
        ShortcutHelper.matchesShortcut(event, advancedSearchShortcut)) {
      final onAdvanced = widget.onAdvancedSearchRequested;
      if (onAdvanced != null) {
        onAdvanced();
        return KeyEventResult.handled;
      }
      showDialogUntilTornDown(
        context: context,
        builder: (context) => const SearchDialog(
          existingTab: null,
          initialSearchMode: SearchMode.advanced,
        ),
      );
      return KeyEventResult.handled;
    }

    if (appReportShortcut.isNotEmpty &&
        ShortcutHelper.matchesShortcut(event, appReportShortcut)) {
      if (!closeOverlayRoutes()) return KeyEventResult.handled;
      showAppReportDialog(context);
      return KeyEventResult.handled;
    }

    // הגדרות; רשימת קיצורי המקשים — הגדרות בלשונית הקיצורים
    final opensShortcutsList = ShortcutHelper.matchesShortcut(
      event,
      shortcutsListShortcut,
    );
    if (opensShortcutsList ||
        ShortcutHelper.matchesShortcut(event, settingsShortcut)) {
      if (!closeOverlayRoutes()) return KeyEventResult.handled;
      if (opensShortcutsList) {
        widget.settingsController?.openTab(SettingsTab.shortcuts);
      }
      context.read<NavigationBloc>().add(
        const NavigateToScreen(Screen.settings),
      );
      return KeyEventResult.handled;
    }

    // כלים
    if (ShortcutHelper.matchesShortcut(event, moreShortcut)) {
      if (!closeOverlayRoutes()) return KeyEventResult.handled;
      ToolsLauncherController.instance.open();
      return KeyEventResult.handled;
    }

    // סימניות
    if (ShortcutHelper.matchesShortcut(event, bookmarksShortcut)) {
      if (!closeOverlayRoutes()) return KeyEventResult.handled;
      if (TitleBarFlyoutController.instance.toggle(
        TitleBarFlyoutKind.bookmarks,
      )) {
        return KeyEventResult.handled;
      }
      showDialogUntilTornDown(
        context: context,
        builder: (context) => const BookmarksDialog(),
      );
      return KeyEventResult.handled;
    }

    // סימניה מרוכזת לכל הספרים הפתוחים (אופציונלי, ללא ברירת מחדל)
    final saveGroupBookmarkShortcut = shortcutOf(
      'key-shortcut-save-group-bookmark',
    );
    if (saveGroupBookmarkShortcut.isNotEmpty &&
        ShortcutHelper.matchesShortcut(event, saveGroupBookmarkShortcut)) {
      if (!closeOverlayRoutes()) return KeyEventResult.handled;
      showSaveGroupBookmarkDialog(context);
      return KeyEventResult.handled;
    }

    // היסטוריה
    if (ShortcutHelper.matchesShortcut(event, historyShortcut)) {
      if (!closeOverlayRoutes()) return KeyEventResult.handled;
      if (TitleBarFlyoutController.instance.toggle(
        TitleBarFlyoutKind.history,
      )) {
        return KeyEventResult.handled;
      }
      showDialogUntilTornDown(
        context: context,
        builder: (context) => const HistoryDialog(),
      );
      return KeyEventResult.handled;
    }

    // החלף שולחן עבודה
    if (ShortcutHelper.matchesShortcut(event, workspaceShortcut)) {
      if (!closeOverlayRoutes()) return KeyEventResult.handled;
      if (TitleBarFlyoutController.instance.toggle(
        TitleBarFlyoutKind.workspaces,
      )) {
        return KeyEventResult.handled;
      }
      showDialogUntilTornDown(
        context: context,
        builder: (context) => const WorkspaceSwitcherDialog(),
      );
      return KeyEventResult.handled;
    }

    // חלון אוצריא נוסף — רק בפלטפורמה תומכת, אחרת הקיצור ממשיך הלאה.
    if (RunnerWindowChannel.canOpenWindows &&
        newWindowShortcut.isNotEmpty &&
        ShortcutHelper.matchesShortcut(event, newWindowShortcut)) {
      unawaited(WindowOpener.current.openEmptyWindow());
      return KeyEventResult.handled;
    }

    // פתיחת כלי לפי קיצור אופציונלי (ללא ברירת מחדל) — דרך deep-link פנימי.
    for (final entry in ShortcutValidator.openToolShortcutKeys.entries) {
      final toolShortcut = shortcutOf(entry.key);
      if (toolShortcut.isNotEmpty &&
          ShortcutHelper.matchesShortcut(event, toolShortcut)) {
        if (!closeOverlayRoutes()) return KeyEventResult.handled;
        AppWindowKeys.of(
          context,
        ).mainWindowScreen.currentState?.handleInternalDeepLink(
          'otzaria://open/tool/${entry.value}',
        );
        return KeyEventResult.handled;
      }
    }

    // פתיחת תוסף פעיל לפי קיצור אופציונלי — דרך deep-link `otzaria://open/plugin/<id>`.
    // מסתמכים על המפתחות הרשומים (תוספים פעילים בלבד) ולא על PluginSystemBloc,
    // כדי לא לדרוש Provider בכל אירוע מקש.
    for (final pluginKey in ShortcutValidator.pluginShortcutKeys) {
      final pluginShortcut = shortcutOf(pluginKey);
      if (pluginShortcut.isNotEmpty &&
          ShortcutHelper.matchesShortcut(event, pluginShortcut)) {
        final pluginId = ShortcutValidator.pluginIdFromShortcutKey(pluginKey);
        if (!closeOverlayRoutes()) return KeyEventResult.handled;
        AppWindowKeys.of(
          context,
        ).mainWindowScreen.currentState?.handleInternalDeepLink(
          'otzaria://open/plugin/$pluginId',
        );
        return KeyEventResult.handled;
      }
    }

    // קיצור דינמי בעריכת טקסט (מחוץ לה הוא טופל כבר ב-early handler).
    final dynamicResult = _handleDynamicShortcut(event);
    if (dynamicResult != null) return dynamicResult;

    final autoScrollShortcut = shortcutOf(
      ShortcutValidator.toggleAutoScrollKey,
    );
    if (autoScrollShortcut.isNotEmpty &&
        ShortcutHelper.matchesShortcut(event, autoScrollShortcut) &&
        !ShortcutHelper.shouldIgnoreWhileEditing(
          event,
          preserveModifiedText: true,
        ) &&
        MiddleClickAutoScroll.toggleAtPointer(context)) {
      return KeyEventResult.handled;
    }

    if (!includeFixedShortcuts) return KeyEventResult.ignored;

    // Ctrl+Tab, Ctrl+1..9, Alt+1, F11 ו-Esc מוצגים בהגדרות בכרטיס "קיצורים קבועים"
    // (shortcuts_settings_tab.dart) — שינוי כאן מחייב עדכון גם שם.
    // Ctrl+Tab / Ctrl+Shift+Tab - מעבר בין טאבים.
    // לא משתמשים ב-matchesShortcut כדי לא להפוך ל-Cmd ב-Mac: Cmd+Tab
    // שמור למערכת ההפעלה, ולכן ב-Mac נשארים עם Ctrl פיזי (זמין שם).
    if (isReadingScreen &&
        event.logicalKey == LogicalKeyboardKey.tab &&
        HardwareKeyboard.instance.isControlPressed &&
        !HardwareKeyboard.instance.isAltPressed &&
        !HardwareKeyboard.instance.isMetaPressed) {
      if (HardwareKeyboard.instance.isShiftPressed) {
        context.read<TabsBloc>().add(NavigateToPreviousTab());
      } else {
        context.read<TabsBloc>().add(NavigateToNextTab());
      }
      return KeyEventResult.handled;
    }

    // Ctrl+1..9 - מעבר ישיר לטאב לפי מיקומו, כמו בדפדפן: 1-8 לטאבים הראשונים
    // ו-9 תמיד לטאב האחרון. נבדק אחרי כל קיצורי matchesShortcut כדי שקיצור
    // מותאם-אישית שהמשתמש שייך ל-Ctrl+ספרה יקבל קדימות. ב-Mac מתקבל גם
    // Cmd+ספרה (המוסכמה בדפדפנים; Ctrl+ספרה שם הוא מעבר שולחן עבודה של המערכת),
    // וב-Ctrl+Tab נשארים עם Ctrl פיזי.
    if (isReadingScreen &&
        ShortcutHelper.isCtrlOrMacCmdOnly &&
        !HardwareKeyboard.instance.isShiftPressed &&
        !HardwareKeyboard.instance.isAltPressed) {
      final digit = _tabDigitForKey(event.logicalKey);
      if (digit != null) {
        final tabsBloc = context.read<TabsBloc>();
        final tabCount = tabsBloc.state.tabs.length;
        if (tabCount > 0) {
          final targetIndex = digit == 9 ? tabCount - 1 : digit - 1;
          if (targetIndex < tabCount) {
            tabsBloc.add(SetCurrentTab(targetIndex));
          }
          return KeyEventResult.handled;
        }
      }
    }

    // Alt+1 / Alt+Shift+1 - הכותרת הבאה/הקודמת ברמה העליונה של תוכן העניינים
    // בספר טקסט (issue #5990). לא בעת הקלדה בשדה.
    if (isReadingScreen && !ShortcutHelper.isEditingText) {
      final tab = context.read<TabsBloc>().state.currentTab;
      if (tab is TextBookTab) {
        final notifier = ShortcutHelper.matchesShortcut(event, 'alt+1')
            ? tab.navNextTopTocNotifier
            : ShortcutHelper.matchesShortcut(event, 'alt+shift+1')
            ? tab.navPreviousTopTocNotifier
            : null;
        if (notifier != null) {
          notifier.value++;
          return KeyEventResult.handled;
        }
      }
    }

    // F11 - מסך מלא (רק בעיון/כלים)
    if (ShortcutHelper.matchesShortcut(event, 'f11')) {
      if (!FullscreenHelper.isAllowedInContext(context)) {
        return KeyEventResult.ignored;
      }
      final newFullscreenState = !context.read<WindowFullscreenCubit>().state;
      FullscreenHelper.toggleFullscreen(context, newFullscreenState);
      return KeyEventResult.handled;
    }

    // F9 - הסתרת סרגל הקורא במסך מלא, או הצגתו הקבועה
    if (ShortcutHelper.matchesShortcut(event, 'f9') &&
        !DeviceChrome.isMobile &&
        context.read<WindowFullscreenCubit>().state) {
      final settings = context.read<SettingsBloc>();
      settings.add(
        UpdateFullscreenAutoHideToolbar(
          !settings.state.fullscreenAutoHideToolbar,
        ),
      );
      return KeyEventResult.handled;
    }

    // ESC - יציאה ממסך מלא
    if (ShortcutHelper.matchesShortcut(event, 'escape')) {
      if (context.read<WindowFullscreenCubit>().state) {
        FullscreenHelper.toggleFullscreen(context, false);
        return KeyEventResult.handled;
      }
    }

    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    // הטיפול בקיצורים רשום כ-late handler גלובלי (initState); ה-scope נשמר
    // כדי שתמיד יהיה יעד פוקוס שממנו אירועי מקלדת נכנסים לעץ.
    return FocusScope(
      node: _shortcutFocusScopeNode,
      autofocus: true,
      onKeyEvent: _handleScopedKeyEvent,
      child: widget.child,
    );
  }
}
