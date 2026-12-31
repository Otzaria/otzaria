import 'dart:async';

import 'package:collection/collection.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:otzaria/core/messages/library_messages.dart';
import 'package:otzaria/core/messages/window_messages.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/core/windowing/app_quit.dart';
import 'package:otzaria/core/windowing/app_window_keys.dart';
import 'package:otzaria/core/windowing/app_window_scope.dart';
import 'package:otzaria/core/windowing/cross_window_tab_drag.dart';
import 'package:otzaria/core/windowing/drag_preview_colors.dart';
import 'package:otzaria/core/windowing/runner_window_channel.dart';
import 'package:otzaria/core/windowing/multiview/in_process_tab_drop.dart';
import 'package:otzaria/core/windowing/window_opener.dart';
import 'package:otzaria/history/bloc/history_bloc.dart';
import 'package:otzaria/history/bloc/history_event.dart';
import 'package:otzaria/navigation/view/reading_tab_strip.dart';
import 'package:otzaria/navigation/view/tab_visuals.dart';
import 'package:otzaria/plugins/bloc/plugin_system_bloc.dart';
import 'package:otzaria/tools/open_tool_tab.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_event.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_event.dart';
import 'package:otzaria/tabs/bloc/tabs_state.dart';
import 'package:otzaria/tabs/models/combined_tab.dart';
import 'package:otzaria/tabs/models/tab.dart';
import 'package:otzaria/tabs/models/searching_tab.dart';
import 'package:otzaria/tabs/models/tool_tab.dart';
import 'package:otzaria/tabs/utils/confirm_close_tabs.dart';
import 'package:otzaria/theme/app_surfaces.dart';
import 'package:otzaria/widgets/misc/app_menu_exports.dart';
import 'package:otzaria/workspaces/bloc/workspace_bloc.dart';
import 'package:otzaria/workspaces/bloc/workspace_event.dart';

/// המקש שמפעיל בחירה מרובה: Ctrl בכל הפלטפורמות, Command במק ובאייפד.
bool get isMultiSelectModifierPressed {
  final keyboard = HardwareKeyboard.instance;
  return switch (defaultTargetPlatform) {
    TargetPlatform.macOS || TargetPlatform.iOS => keyboard.isMetaPressed,
    _ => keyboard.isControlPressed,
  };
}

/// Ctrl/Cmd+לחיצה ו-Shift+לחיצה בונים בחירה מרובה לסגירה קבוצתית (כמו
/// בדפדפן) בלי להחליף את הכרטיסיה הפעילה; לחיצה רגילה מנקה בחירה קיימת.
/// מחזיר true כשהלחיצה נוצלה לבחירה.
bool applyTabSelectionClick(
  BuildContext context,
  OpenedTab tab,
  TabsState state,
) {
  if (isMultiSelectModifierPressed) {
    context.read<TabsBloc>().add(ToggleTabSelection(tab));
    return true;
  }
  if (HardwareKeyboard.instance.isShiftPressed) {
    context.read<TabsBloc>().add(SelectTabRange(tab));
    return true;
  }
  if (state.selectedTabs.isNotEmpty) {
    context.read<TabsBloc>().add(const ClearTabSelection());
  }
  return false;
}

/// [ReadingTabStrip] מחוברת ל-[TabsBloc] ולגרירה בין חלונות — אותו חיבור
/// לשורה האופקית ולעמודה האנכית, כדי ששתיהן יתנהגו בגרירה אותו דבר.
ReadingTabStrip buildTabsReadingTabStrip(
  BuildContext context, {
  required TabsState state,
  required CrossWindowTabDrag crossWindowDrag,
  required List<double> widths,
  required Widget Function(OpenedTab tab, int index, double extent) tabBuilder,
  VoidCallback? onTabGestureClaimed,
  Axis axis = Axis.horizontal,
  bool scrollable = false,
  double? crossExtent,
}) {
  // בדסקטופ גרירת-עכבר על טאב מסדרת אותו מיד (כמו כרום); בנייד נדרשת לחיצה
  // ארוכה כדי שהחלקה/גלילה במגע לא תזיז טאב בטעות.
  final platform = Theme.of(context).platform;
  final isDesktop =
      platform == TargetPlatform.windows ||
      platform == TargetPlatform.linux ||
      platform == TargetPlatform.macOS;

  void activateTab(OpenedTab tab) {
    final bloc = context.read<TabsBloc>();
    final index = bloc.state.tabs.indexOf(tab);
    if (index != -1 && index != bloc.state.currentTabIndex) {
      bloc.add(SetCurrentTab(index));
    }
  }

  return ReadingTabStrip(
    stripColor: AppSurfaces.readerBackground(context),
    axis: axis,
    scrollable: scrollable,
    selectedIndex: state.currentTabIndex,
    crossExtent: crossExtent,
    tabs: state.tabs,
    widths: widths,
    requireLongPressToDrag: !isDesktop,
    singleTabDraggable:
        RunnerWindowChannel.canDragTabsOut &&
        !AppWindowScope.roleOf(context).isPrimaryView,
    onReorder: (tab, newIndex) =>
        context.read<TabsBloc>().add(MoveTab(tab, newIndex)),
    allowsShortDropSelection: (event) =>
        !isMultiSelectModifierPressed &&
        !HardwareKeyboard.instance.isShiftPressed &&
        !hitTestTabAction(event),
    onShortDropInPlace: activateTab,
    onShortMouseGesture: onTabGestureClaimed,
    // בעמודה הצדדית החלונית מכסה את הכרטיסיות שמתחת, ולכן שם היא נשארת
    // שקופה לעכבר כדי לא לחסום את המעבר אליהן.
    onPreviewActivate: axis == Axis.horizontal ? activateTab : null,
    // חלונית של טאב מפוצל שנגררת לרצועה חוזרת לכרטיסייה עצמאית.
    acceptsExternal: (tab) => context.read<TabsBloc>().state.tabs.any(
      (t) => t is CombinedTab && t.sibling(tab) != null,
    ),
    onExternalDrop: (tab, insertIndex) => context.read<TabsBloc>().add(
      DetachPane(tab, insertIndex: insertIndex),
    ),
    onDragStarted: (draggedTab, cancelDrag, session) {
      onTabGestureClaimed?.call();
      crossWindowDrag.begin(
        draggedTab,
        DragPreviewColors.of(context),
        tabsBloc: context.read<TabsBloc>(),
        cancelDrag: cancelDrag,
        sourceWindow: AppWindowKeys.of(context).id,
        session: session,
      );
    },
    onTabSnapshot: RunnerWindowChannel.canDragTabsOut
        ? (_, snapshot, session) =>
              crossWindowDrag.applySnapshot(snapshot, session)
        : null,
    onDragFinishedAnywhere: crossWindowDrag.end,
    onTearOutChanged: crossWindowDrag.setPointerLeftStrip,
    onDroppedOutside: RunnerWindowChannel.canDragTabsOut
        ? (tab, session) => crossWindowDrag.handleDroppedOutside(
            tab,
            context.read<TabsBloc>(),
            session,
          )
        : null,
    tabBuilder: tabBuilder,
  );
}

/// סוגר כרטיסיה ורושם אותה בהיסטוריה.
///
/// כל פונקציות הסגירה כאן לוכדות את ה-blocs לפני ה-await של דיאלוג האישור,
/// כי ה-context של תפריט ההקשר עלול להתפרק בזמן שהדיאלוג פתוח.
Future<void> closeTabWithHistory(BuildContext context, OpenedTab tab) async {
  final historyBloc = context.read<HistoryBloc>();
  final tabsBloc = context.read<TabsBloc>();
  if (!await confirmCloseTabs(context, [tab])) return;
  historyBloc.add(AddHistory(tab));
  tabsBloc.add(RemoveTab(tab));
}

/// סוגר חלונית אחת מלשונית מפוצלת; אחותה נשארת ככרטיסיה רגילה במקומה.
Future<void> closePaneWithHistory(
  BuildContext context,
  OpenedTab pane,
) async {
  final historyBloc = context.read<HistoryBloc>();
  final tabsBloc = context.read<TabsBloc>();
  if (!await confirmCloseTabs(context, [pane])) return;
  historyBloc.add(AddHistory(pane));
  tabsBloc.add(ClosePane(pane));
}

/// סוגר את כל הכרטיסיות שבבחירה המרובה בפעולה אחת.
Future<void> closeSelectedTabsWithHistory(BuildContext context) async {
  final tabsBloc = context.read<TabsBloc>();
  final historyBloc = context.read<HistoryBloc>();
  final tabsToClose = List<OpenedTab>.from(tabsBloc.state.selectedTabs);
  if (tabsToClose.isEmpty) return;
  if (!await confirmCloseTabs(context, tabsToClose)) return;
  // אירוע קבוצתי אחד — אירועי AddHistory נפרדים מעובדים במקביל ועלולים
  // לדרוס זה את זה.
  historyBloc.add(AddHistoryForTabs(tabsToClose));
  tabsBloc.add(RemoveTabs(tabsToClose));
}

/// סוגר את כל הכרטיסיות שאינן מוצמדות ורושם אותן בהיסטוריה.
Future<void> closeAllTabsWithHistory(BuildContext context) async {
  final tabsBloc = context.read<TabsBloc>();
  final historyBloc = context.read<HistoryBloc>();
  final closing = tabsBloc.state.tabs.where((t) => !t.isPinned).toList();
  if (!await confirmCloseTabs(context, closing)) return;
  historyBloc.add(
    AddHistoryForTabs(closing.where((t) => t is! SearchingTab).toList()),
  );
  tabsBloc.add(CloseAllTabs());
}

/// סוגר את כל הכרטיסיות מלבד [keepTab], [alsoKeep] והמוצמדות.
Future<void> closeOtherTabsConfirmed(
  BuildContext context,
  OpenedTab keepTab, {
  List<OpenedTab> alsoKeep = const [],
}) async {
  final tabsBloc = context.read<TabsBloc>();
  final closing = tabsBloc.state.tabs
      .where((t) => t != keepTab && !alsoKeep.contains(t) && !t.isPinned)
      .toSet();
  if (!await confirmCloseTabs(context, closing)) return;
  tabsBloc.add(CloseOtherTabs(keepTab, confirmedTabs: closing));
}

/// סוגר את הכרטיסיות שאחרי [tab] ברצועה, מלבד המוצמדות.
Future<void> closeTabsAfterWithHistory(
  BuildContext context,
  OpenedTab tab,
) async {
  final tabsBloc = context.read<TabsBloc>();
  final historyBloc = context.read<HistoryBloc>();
  final tabs = tabsBloc.state.tabs;
  final index = tabs.indexOf(tab);
  if (index == -1) return;
  final closing = tabs.skip(index + 1).where((t) => !t.isPinned).toList();
  if (closing.isEmpty) return;
  if (!await confirmCloseTabs(context, closing)) return;
  historyBloc.add(AddHistoryForTabs(closing));
  tabsBloc.add(RemoveTabs(closing));
}

/// תפריט ההקשר של כרטיסיה, משותף לרצועה העליונה ולעמודה האנכית.
///
/// [onCloseTab] / [onCloseSelectedTabs] מוזרקים כי הרצועה העליונה מקפיאה
/// את רוחב הכרטיסיות בסגירה, והעמודה האנכית לא.
List<AppContextMenuEntry> buildTabContextMenuEntries(
  BuildContext context,
  OpenedTab tab,
  TabsState state, {
  required void Function(OpenedTab tab) onCloseTab,
  required VoidCallback onCloseSelectedTabs,
  bool isVertical = false,
}) {
  final tabIndex = state.tabs.indexOf(tab);
  final hasClosableAfter =
      tabIndex != -1 && state.tabs.skip(tabIndex + 1).any((t) => !t.isPinned);
  // על טאב שנכלל בבחירה מרובה הצמדה, "סגור", "סגור את האחרים", "שיכפול",
  // העברה לחלון ו"העבר לשולחן עבודה" חלים על כל הקבוצה (כמו בדפדפן).
  final inSelection =
      state.selectedTabs.length > 1 && state.selectedTabs.contains(tab);
  final group = inSelection ? state.selectedTabs : const <OpenedTab>[];
  // הקבוצה לפי הסדר ברצועה.
  final actionTabs = inSelection
      ? state.tabs.where(state.selectedTabs.contains).toList()
      : [tab];
  final duplicable = actionTabs
      .where(
        (t) =>
            t is! ToolTab ||
            t.isBuiltIn ||
            pluginToolAllowsMultipleInstances(
              context.read<PluginSystemBloc>().state,
              t.toolId,
            ),
      )
      .toList();
  final transferTargets = RunnerWindowChannel.canOpenWindows
      ? _transferTargets(context)
      : const <WindowPeer>[];
  final entries = <AppContextMenuEntry>[
    AppContextMenuEntry(
      label: tab.isPinned
          ? context.settingsText('בטל הצמדת כרטיסייה')
          : context.settingsText('הצמד כרטיסייה'),
      onTap: () =>
          context.read<TabsBloc>().add(TogglePinTab(tab, group: group)),
    ),
    if (inSelection)
      AppContextMenuEntry(
        label: context.settingsText(
          'סגור {count} כרטיסיות',
          args: {'count': state.selectedTabs.length},
        ),
        onTap: onCloseSelectedTabs,
      )
    else
      AppContextMenuEntry(
        label: context.settingsText('סגור'),
        onTap: () => onCloseTab(tab),
      ),
    AppContextMenuEntry(
      label: context.settingsText('סגור הכל'),
      onTap: () => closeAllTabsWithHistory(context),
    ),
    AppContextMenuEntry(
      label: context.settingsText('סגור את האחרים'),
      onTap: () => closeOtherTabsConfirmed(context, tab, alsoKeep: group),
    ),
    if (hasClosableAfter)
      AppContextMenuEntry(
        label: isVertical
            ? context.settingsText('סגור את הכרטיסיות שמתחת')
            : Directionality.of(context) == TextDirection.rtl
            ? context.settingsText('סגור כרטיסיות משמאל')
            : context.settingsText('סגור כרטיסיות מימין'),
        onTap: () => closeTabsAfterWithHistory(context, tab),
      ),
    if (duplicable.isNotEmpty)
      AppContextMenuEntry(
        label: context.settingsText('שיכפול'),
        onTap: () {
          if (inSelection) {
            _duplicateTabs(context, tab, duplicable);
          } else if (tab is ToolTab && tab.isPlugin) {
            openPluginToolInstanceById(context, tab.toolId, cloneOf: tab);
          } else {
            context.read<TabsBloc>().add(CloneTab(tab));
          }
        },
      ),
    // הכרטיסיה עוברת לחלון חדש: היא נפתחת שם ונסגרת כאן. הסדר חשוב —
    // פותחים תחילה, וסוגרים רק אחרי שהבקשה נמסרה ל-runner, כדי שכשל
    // בפתיחה לא יאבד את הכרטיסיה.
    if (RunnerWindowChannel.canOpenWindows)
      AppContextMenuEntry(
        label: context.settingsText('העבר לחלון חדש'),
        onTap: () => moveTabsToNewWindow(context, tab, actionTabs),
      ),
    // תת-תפריט של החלונות הפתוחים האחרים, בדיוק כמו "הצג לצד". מופיע רק
    // כשיש לאן להעביר — פריט מושבת לא היה מוסיף מידע.
    if (transferTargets.isNotEmpty)
      AppContextMenuEntry(
        label: context.settingsText('העבר לחלון קיים'),
        children: [
          for (final peer in transferTargets)
            AppContextMenuEntry(
              label: peer.tabCount > 1
                  ? WindowMessages.peerWithTabs(peer.title, peer.tabCount)
                  : context.contentText(peer.title),
              onTap: () => _moveTabsToExistingWindow(
                context,
                tab,
                actionTabs,
                peer.slot,
              ),
            ),
        ],
      ),
    if (RunnerWindowChannel.canOpenWindows)
      AppContextMenuEntry(
        label: context.settingsText('חלון חדש'),
        onTap: () => unawaited(WindowOpener.current.openEmptyWindow()),
      ),
    // סגירת החלונות אחד-אחד מוחקת את הכרטיסיות שלהם; כאן כולם נשמרים להפעלה הבאה.
    if (transferTargets.isNotEmpty)
      AppContextMenuEntry(
        label: context.settingsText('יציאה מכל החלונות'),
        onTap: () => unawaited(
          AppQuit.quitAll(
            AppQuitReason.user,
            window: AppWindowScope.controllerOf(context),
          ),
        ),
      ),
    const AppContextMenuEntry.divider(),
  ];

  // טאב שכבר מפוצל אינו נכנס לפיצול נוסף: הפיצול הוא לשתי חלוניות בלבד.
  final otherTabs = tab is CombinedTab
      ? const <OpenedTab>[]
      : state.tabs.where((t) => t != tab && t is! CombinedTab).toList();
  // בלי טאב נוסף, או בלי מקום לשתי חלוניות קריאות, אין לאן להציג לצד.
  if (otherTabs.isEmpty || !canSplitReadingArea(context.read<TabsBloc>())) {
    entries.add(
      AppContextMenuEntry(
        label: context.settingsText('הצג לצד'),
        enabled: false,
      ),
    );
  } else {
    entries.add(
      AppContextMenuEntry(
        label: context.settingsText('הצג לצד'),
        children: otherTabs
            .map(
              (otherTab) => AppContextMenuEntry(
                label: context.contentText(otherTab.title),
                onTap: () => context.read<TabsBloc>().add(
                  CreateCombinedTab(rightTab: tab, leftTab: otherTab),
                ),
              ),
            )
            .toList(),
      ),
    );
  }

  if (tab is CombinedTab) {
    // לחיצה ימנית אינה מחליפה טאב פעיל, לכן האירועים מקבלים אינדקס מפורש.
    final tabIndex = state.tabs.indexOf(tab);
    entries.addAll([
      AppContextMenuEntry(
        label: context.settingsText('סגור חלונית'),
        children: [
          for (final pane in leafPanes(tab))
            AppContextMenuEntry(
              label: context.contentText(pane.title),
              onTap: () => closePaneWithHistory(context, pane),
            ),
        ],
      ),
      AppContextMenuEntry(
        label: context.settingsText('החלף צדדים'),
        onTap: () => context.read<TabsBloc>().add(
          SwapSideBySideTabs(tabIndex: tabIndex),
        ),
      ),
      AppContextMenuEntry(
        label: context.settingsText('חזרה לתצוגה רגילה'),
        onTap: () => context.read<TabsBloc>().add(ExpandCombinedTab(tabIndex)),
      ),
    ]);
  }

  entries.addAll([
    const AppContextMenuEntry.divider(),
    _buildTabsPlacementEntry(context),
    AppContextMenuEntry(
      label: context.settingsText('כרטיסיות פתוחות'),
      // childrenBuilder + stream: הרשימה נבנית מחדש בכל שינוי במצב הכרטיסיות,
      // כך שסגירת כרטיסייה דרך ה-X מסירה את שורתה והתפריט נשאר פתוח.
      childrenBuilder: () => _openTabsMenuEntries(
        context,
        context.read<TabsBloc>().state.tabs,
        onCloseTab,
      ),
      childrenRefreshStream: context.read<TabsBloc>().stream,
    ),
    _buildMoveToWorkspaceMenuEntry(context, actionTabs),
  ]);

  return entries;
}

/// החלונות שבתהליך מלבד זה שהתפריט נפתח בו.
List<WindowPeer> _transferTargets(BuildContext context) =>
    InProcessTabDrops.current.transferTargets(AppWindowKeys.of(context).id);

/// משכפל כל כרטיסיה ב-[tabs] אל מיד אחריה, והעותק של [clicked] הוא הפעיל.
void _duplicateTabs(
  BuildContext context,
  OpenedTab clicked,
  List<OpenedTab> tabs,
) {
  final tabsBloc = context.read<TabsBloc>();
  for (final tab in tabs.reversed) {
    final inBackground = tab != clicked;
    if (tab is ToolTab && tab.isPlugin) {
      openPluginToolInstanceById(
        context,
        tab.toolId,
        cloneOf: tab,
        inBackground: inBackground,
        anchorClone: true,
      );
    } else {
      tabsBloc.add(
        AddTab(
          TabsBloc.duplicateTab(tab),
          insertAfter: tab,
          inBackground: inBackground,
        ),
      );
    }
  }
}

/// בדיקות משותפות ל"העבר לחלון חדש" ול"העבר לחלון קיים": כרטיסיות שאינן
/// ניתנות להעברה נשארות כאן (הודעה אחת), ואישור אחד על מצב ה-JS של תוספים
/// שאובד בהעברה. מחזיר את הכרטיסיות שיועברו.
Future<List<OpenedTab>> _confirmTabsTransfer(
  BuildContext context,
  List<OpenedTab> tabs,
) async {
  final movable = tabs.where(RunnerWindowChannel.canTransfer).toList();
  if (movable.length < tabs.length) {
    UiSnack.showError(WindowMessages.cannotTransferTab);
  }
  if (movable.isEmpty || !await confirmCloseTabs(context, movable)) {
    return const [];
  }
  return movable;
}

/// [tabs] עוברות יחד לחלון חדש אחד, ו-[clicked] פעילה בו.
///
/// גם שחרור כרטיסיה באמצע אזור הקריאה עובר כאן (#7119), כדי שהכללים יהיו
/// זהים לתפריט. [origin]: נקודת מסך שבה ייפתח החלון; בלעדיה — המיקום הרגיל.
Future<void> moveTabsToNewWindow(
  BuildContext context,
  OpenedTab clicked,
  List<OpenedTab> tabs, {
  ({int x, int y})? origin,
}) async {
  final tabsBloc = context.read<TabsBloc>();
  final self = AppWindowKeys.of(context).id;
  // ⚠️ נבדק **לפני** הפעולה ולא בדיעבד: `openWindow` ממתין עד 20 שניות,
  // והמשתמש היה מקבל "אפשר לפתוח עד N חלונות" רק בסופן.
  if (!await WindowOpener.current.canOpenAnotherWindow()) {
    await WindowOpener.current.reportOpenWindowFailure();
    return;
  }
  if (!context.mounted) return;
  final moving = await _confirmTabsTransfer(context, tabs);
  if (moving.isEmpty) return;

  final opened = await WindowOpener.current.openWindow(
    tab: moving.contains(clicked) ? clicked : moving.first,
    tabs: moving.length > 1 ? moving : const [],
    origin: origin,
  );
  if (opened) {
    InProcessTabDrops.current.removeMovedTabs(self, tabsBloc, moving);
  } else {
    await WindowOpener.current.reportOpenWindowFailure();
  }
}

/// [tabs] עוברות לפי הסדר לחלון [slot], ו-[clicked] פעילה בו.
Future<void> _moveTabsToExistingWindow(
  BuildContext context,
  OpenedTab clicked,
  List<OpenedTab> tabs,
  int slot,
) async {
  final tabsBloc = context.read<TabsBloc>();
  final self = AppWindowKeys.of(context).id;
  final moving = await _confirmTabsTransfer(context, tabs);
  if (moving.isEmpty) return;

  final drops = InProcessTabDrops.current;
  // היעד מפעיל כל כרטיסיה שהוא קולט, ולכן [clicked] נשלחת אחרונה — אל
  // מקומה בין חברותיה, אחרי הכרטיסיות שכבר היו ביעד.
  final last = moving.contains(clicked) ? clicked : moving.last;
  final baseCount = drops
      .transferTargets(self)
      .firstWhereOrNull((peer) => peer.slot == slot)
      ?.tabCount;
  final lastPosition = moving.indexOf(last);
  final moved = <OpenedTab>[];
  var refused = false;
  try {
    for (final tab in [...moving.where((t) => t != last), last]) {
      final before = moved.where((t) => moving.indexOf(t) < lastPosition);
      final sent = await drops.sendTabToWindow(
        slot,
        tab,
        index: tab == last && moving.length > 1 && baseCount != null
            ? baseCount + before.length
            : null,
      );
      if (sent == true) moved.add(tab);
      if (sent == false) refused = true;
    }
  } finally {
    // יעד שכבר אישר העברה שומר את העותק גם אם ההעברה הבאה נכשלה.
    drops.removeMovedTabs(self, tabsBloc, moved);
  }
  if (moved.length == moving.length) return;
  UiSnack.showError(
    refused
        ? WindowMessages.transferFailed
        : WindowMessages.transferUnconfirmed,
  );
}

/// החלפה בין רצועת הכרטיסיות שבכותרת לעמודה האנכית שבצד.
AppContextMenuEntry _buildTabsPlacementEntry(BuildContext context) {
  final onSide = context.read<SettingsBloc>().state.readingTabsOnSide;
  return AppContextMenuEntry(
    label: onSide
        ? context.settingsText('הצג כרטיסיות למעלה')
        : context.settingsText('הצג כרטיסיות בצד'),
    onTap: () => context.read<SettingsBloc>().add(
      UpdateReadingTabsPlacement(
        onSide
            ? SettingsRepository.readingTabsPlacementTop
            : SettingsRepository.readingTabsPlacementSide,
      ),
    ),
  );
}

List<AppContextMenuEntry> _openTabsMenuEntries(
  BuildContext context,
  List<OpenedTab> tabs,
  void Function(OpenedTab tab) onCloseTab,
) {
  // ללא מיון — הרשימה משקפת את סדר הכרטיסיות בשורת הכרטיסיות.
  return tabs.map((tab) {
    return AppContextMenuEntry(
      label: context.contentText(tab.title),
      onTap: () {
        final index = tabs.indexOf(tab);
        context.read<TabsBloc>().add(SetCurrentTab(index));
      },
      trailing: Align(
        alignment: AlignmentDirectional.centerEnd,
        child: IconButton(
          tooltip: context.settingsText('סגור'),
          visualDensity: VisualDensity.compact,
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
          icon: const Icon(FluentIcons.dismiss_24_regular, size: 14),
          // סגירת הכרטיסייה מעדכנת את ה-TabsBloc; ה-childrenRefreshStream
          // יבנה מחדש את הרשימה ושורת הכרטיסייה תיעלם.
          onPressed: () => onCloseTab(tab),
          splashRadius: 16,
        ),
      ),
    );
  }).toList();
}

/// בונה פריט תפריט להעברת [tabs] לשולחן עבודה אחר.
AppContextMenuEntry _buildMoveToWorkspaceMenuEntry(
  BuildContext context,
  List<OpenedTab> tabs,
) {
  final workspaceState = context.read<WorkspaceBloc>().state;

  final otherWorkspaces = workspaceState.workspaces
      .where((w) => w.id != workspaceState.activeWorkspaceId)
      .toList();

  if (otherWorkspaces.isEmpty) {
    return AppContextMenuEntry(
      label: context.settingsText('העבר לשולחן עבודה'),
      enabled: false,
    );
  }

  return AppContextMenuEntry(
    label: context.settingsText('העבר לשולחן עבודה'),
    children: otherWorkspaces.map((workspace) {
      return AppContextMenuEntry(
        label: context.contentText(workspace.name),
        onTap: () => _moveTabsToWorkspace(context, tabs, workspace.id),
      );
    }).toList(),
  );
}

Future<void> _moveTabsToWorkspace(
  BuildContext context,
  List<OpenedTab> tabs,
  String targetWorkspaceId,
) async {
  final tabsBloc = context.read<TabsBloc>();
  final workspaceBloc = context.read<WorkspaceBloc>();
  final sourceWorkspaceId = workspaceBloc.state.activeWorkspaceId;
  final windowKeys = AppWindowKeys.of(context);
  if (workspaceBloc.state.isChangingTabs) return;
  // ההעברה סוגרת את הכרטיסיות כאן; מצב ה-JS של תוסף אינו עובר איתן.
  if (!await confirmCloseTabs(context, tabs)) return;
  final workspaceState = workspaceBloc.state;
  if (sourceWorkspaceId != workspaceState.activeWorkspaceId ||
      workspaceState.isChangingTabs) {
    return;
  }

  // שולחן היעד יכול להימחק בחלון אחר בין בניית התפריט לבחירה.
  final targetWorkspace = workspaceState.workspaces.firstWhereOrNull(
    (w) => w.id == targetWorkspaceId,
  );
  if (targetWorkspace == null) {
    UiSnack.showError(
      LibraryMessages.workspaceNoLongerExists,
      window: windowKeys,
    );
    return;
  }

  final selected = tabs.toSet();
  workspaceBloc.add(
    MoveTabsToWorkspace(
      sourceWorkspaceId: sourceWorkspaceId,
      tabs: tabs,
      targetWorkspaceId: targetWorkspaceId,
      readCurrentTabs: () {
        final state = tabsBloc.state;
        return (
          tabs: state.tabs,
          activeTabIndex: state.currentTabIndex,
          activePane: state.activePaneSide,
        );
      },
      activeIndexAfterRemoving: tabsBloc.activeIndexAfterRemoving,
      onTabsMoved: () async {
        if (!tabsBloc.state.tabs.any(selected.contains)) return;
        final removed = tabsBloc.stream.firstWhere(
          (state) => !state.tabs.any(selected.contains),
        );
        tabsBloc.add(
          tabs.length == 1 ? RemoveTab(tabs.single) : RemoveTabs(tabs),
        );
        await removed;
      },
      onCompleted: (moved) {
        if (!moved) return;
        UiSnack.show(
          LibraryMessages.tabsMovedToWorkspace(
            tabs.length,
            targetWorkspace.name,
          ),
          window: windowKeys,
        );
      },
    ),
  );
}
