import 'package:flutter/widgets.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/core/messages/library_messages.dart';
import 'package:otzaria/core/messages/tools_messages.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/navigation/bloc/navigation_bloc.dart';
import 'package:otzaria/navigation/bloc/navigation_event.dart';
import 'package:otzaria/navigation/bloc/navigation_state.dart';
import 'package:otzaria/plugins/bloc/plugin_system_bloc.dart';
import 'package:otzaria/plugins/bloc/plugin_system_state.dart';
import 'package:otzaria/plugins/services/plugin_usage_tracker.dart';
import 'package:otzaria/plugins/utils/plugin_safe_mode.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_event.dart';
import 'package:otzaria/tabs/models/combined_tab.dart';
import 'package:otzaria/tabs/models/tab.dart';
import 'package:otzaria/tabs/models/tool_tab.dart';
import 'package:otzaria/tools/tool_catalog_entry.dart';
import 'package:otzaria/tools/tool_query.dart';

export 'package:otzaria/tabs/models/tool_tab.dart'
    show
        kMaxPluginToolInstances,
        openToolInstanceCount,
        hasRoomForPluginInstance;

/// פותח כלי ככרטיסיה במסך העיון.
///
/// כלי שכבר פתוח ממוקד (dedupeKey) ומקבל את [query]; מופע נוסף של תוסף נפתח
/// דרך [openPluginToolInstanceById].
///
/// [userInitiated] כבוי כשתוסף פתח את הדף בעצמו: זה עדיין לא שימוש של המשתמש.
void openToolTab(
  BuildContext context,
  ToolCatalogEntry entry, {
  ToolQuery? query,
  bool userInitiated = true,
}) {
  if (userInitiated) PluginUsageTracker.instance.recordUse(entry.toolId);
  context.read<TabsBloc>().add(
    OpenOrFocusTab(
      ToolTab(toolId: entry.toolId, title: entry.label, query: query),
    ),
  );
  context.read<NavigationBloc>().add(
    const NavigateToScreen(Screen.reading),
  );
}

/// בונה טאב של מופע נוסף לכלי — בלי dedupeKey, כך שפתיחתו לא תמקד טאב קיים.
///
/// [title] הוא שם מותאם שהתוסף ביקש לפתיחה הזו; בלעדיו הכותרת היא שם התוסף.
ToolTab newToolTabInstance(ToolCatalogEntry entry, {String? title}) => ToolTab(
  toolId: entry.toolId,
  title: title ?? entry.label,
  allowMultipleInstances: true,
  preserveTitleOnPluginLoad: title != null,
);

/// האם המניפסט המותקן מאפשר שכפול מתוך תפריט הכרטיסיה.
bool pluginToolAllowsMultipleInstances(
  PluginSystemState state,
  String toolId,
) =>
    state is PluginSystemLoaded &&
    state.plugins.any(
      (plugin) =>
          plugin.pluginId == toolId && plugin.manifest.allowMultipleInstances,
    );

/// פותח מופע נוסף של תוסף מותקן בכרטיסיה חדשה — הנתיב של `plugin.openSelf`
/// עם `newTab: true`.
///
/// מחזיר את מזהה המופע שנפתח, או `null` כשהפתיחה נדחתה: הכלי אינו זמין, או
/// שכבר פתוחות [kMaxPluginToolInstances] כרטיסיות שלו (בשני המקרים מוצגת הודעה).
/// כשרשימת התוספים עדיין נטענת הכרטיסיה נפתחת עם כותרת גיבוי, כמו ב-
/// [openToolTabById].
///
/// [title] קובע את כותרת הכרטיסיה החדשה בלבד (לא של שכפול, שנושא את כותרת
/// המקור). הוא נקבע בפתיחה ואינו משתנה אחריה.
///
/// [inBackground]: הכרטיסיה החדשה אינה נעשית פעילה (שיכפול של בחירה מרובה).
/// [insertAdjacent] כבוי בפתיחה מהפלוס כדי להוסיף בסוף השורה.
/// [anchorClone]: בשיכפול קבוצה, מיקום המקור נקבע בעת ההכנסה.
String? openPluginToolInstanceById(
  BuildContext context,
  String pluginId, {
  ToolTab? cloneOf,
  String? title,
  bool insertAdjacent = true,
  bool inBackground = false,
  bool anchorClone = false,
}) {
  final settingsState = context.read<SettingsBloc>().state;
  final result = lookupTool(
    pluginId,
    hiddenBuiltInToolIds: settingsState.hiddenBuiltInToolIds,
    isOfflineMode: settingsState.isOfflineMode,
    pluginState: context.read<PluginSystemBloc>().state,
  );
  final ToolTab tab;
  switch (result) {
    case ToolAvailable(:final entry):
      if (entry.plugin?.manifest.allowMultipleInstances != true) return null;
      tab = cloneOf == null
          ? newToolTabInstance(entry, title: title)
          : (cloneOf.clone(allowMultipleInstances: true) as ToolTab
              ..isPinned = false);
    case ToolUnavailable(reason: ToolUnavailableReason.loading):
      if (cloneOf != null) return null;
      tab = ToolTab(
        toolId: pluginId,
        title: title ?? ToolTab.fallbackTitleFor(pluginId),
        allowMultipleInstances: true,
        preserveTitleOnPluginLoad: title != null,
      );
    case ToolUnavailable(:final reason, :final name):
      UiSnack.showError(toolUnavailableMessage(reason, name, pluginId));
      return null;
  }
  if (cloneOf != null) PluginUsageTracker.instance.recordUse(pluginId);
  final tabsBloc = context.read<TabsBloc>();
  if (cloneOf != null && !tabsBloc.state.tabs.contains(cloneOf)) {
    tab.dispose();
    return null;
  }
  if (!hasRoomForPluginInstance(
    tabsBloc.state.tabs,
    pluginId,
    pending: tabsBloc.pendingToolInstanceCount(pluginId),
  )) {
    tab.dispose();
    UiSnack.showError(
      ToolsMessages.pluginInstanceLimitReached(
        tab.baseTitle,
        kMaxPluginToolInstances,
      ),
    );
    return null;
  }
  return _dispatchInstanceTab(
    context,
    tab,
    adjacentTo: cloneOf,
    insertAdjacent: insertAdjacent,
    inBackground: inBackground,
    anchorClone: anchorClone,
  );
}

String _dispatchInstanceTab(
  BuildContext context,
  ToolTab tab, {
  ToolTab? adjacentTo,
  required bool insertAdjacent,
  bool inBackground = false,
  bool anchorClone = false,
}) {
  final tabsBloc = context.read<TabsBloc>();
  if (adjacentTo == null) {
    tabsBloc.add(OpenOrFocusTab(tab, insertAdjacent: insertAdjacent));
  } else {
    tabsBloc.add(
      AddTab(
        tab,
        index: anchorClone ? null : tabsBloc.state.tabs.indexOf(adjacentTo) + 1,
        insertAfter: anchorClone ? adjacentTo : null,
        inBackground: inBackground,
      ),
    );
  }
  context.read<NavigationBloc>().add(
    const NavigateToScreen(Screen.reading),
  );
  return tab.instanceId;
}

/// פותח כלי לפי מזהה בלבד — לקישורים עמוקים, קיצורי מקלדת ופריטים מוצמדים
/// לסרגל הניווט.
///
/// כשמערכת התוספים עדיין נטענת הכרטיסיה נפתחת אופטימיסטית עם כותרת גיבוי;
/// `ToolTabScreen` מציג טעינה עד שהמצב האמיתי ידוע. בכל סיבת אי-זמינות אחרת
/// מוצגת הודעה מפורשת במקום שתיקה.
void openToolTabById(
  BuildContext context,
  String toolId, {
  ToolQuery? query,
  bool userInitiated = true,
}) {
  final settingsState = context.read<SettingsBloc>().state;
  final result = lookupTool(
    toolId,
    hiddenBuiltInToolIds: settingsState.hiddenBuiltInToolIds,
    isOfflineMode: settingsState.isOfflineMode,
    pluginState: context.read<PluginSystemBloc>().state,
  );

  switch (result) {
    case ToolAvailable(:final entry):
      openToolTab(context, entry, query: query, userInitiated: userInitiated);
    case ToolUnavailable(reason: ToolUnavailableReason.loading):
      if (userInitiated) PluginUsageTracker.instance.recordUse(toolId);
      context.read<TabsBloc>().add(
        OpenOrFocusTab(
          ToolTab(
            toolId: toolId,
            title: ToolTab.fallbackTitleFor(toolId),
            query: query,
          ),
        ),
      );
      context.read<NavigationBloc>().add(
        const NavigateToScreen(Screen.reading),
      );
    case ToolUnavailable(:final reason, :final name):
      UiSnack.showError(toolUnavailableMessage(reason, name, toolId));
  }
}

/// הכרטיסיות הפתוחות של תוספים שכבר אינם מותקנים.
///
/// מחיקת תוסף חייבת לסגור את הכרטיסיה שלו — אחרת נשארת כרטיסיה עם "הכלי אינו
/// זמין" שהמשתמש צריך לסגור ידנית. תוסף מושבת או מוסתר מהכלים אינו נכלל כאן:
/// הוא עדיין מותקן והמשתמש יכול להחזירו מההגדרות, ולכן ההודעה בכרטיסיה היא
/// המשוב הנכון.
List<ToolTab> orphanedPluginToolTabs(
  List<OpenedTab> tabs,
  Iterable<String> installedPluginIds,
) {
  final installed = installedPluginIds.toSet();
  return tabs
      .whereType<ToolTab>()
      .where((tab) => tab.isPlugin && !installed.contains(tab.toolId))
      .toList();
}

/// כמו [orphanedPluginToolTabs], לפי מצב מערכת התוספים.
///
/// כל עוד הרשימה עדיין נטענת מוחזרת רשימה ריקה: באותו רגע אין דרך לדעת מה
/// מותקן, וסגירה הייתה מוחקת כרטיסיות תקינות — למשל בעלייה, כשהכרטיסיות
/// משוחזרות לפני שרישום התוספים נקרא.
List<ToolTab> orphanedPluginToolTabsForState(
  List<OpenedTab> tabs,
  PluginSystemState pluginState,
) {
  if (pluginState is! PluginSystemLoaded) return const [];
  return orphanedPluginToolTabs(
    tabs,
    pluginState.plugins.map((p) => p.pluginId),
  );
}

/// סוגר כרטיסיות של תוספים שהוסרו.
///
/// נקרא משני כיוונים: כשרשימת התוספים משתנה (הסרה — שיכולה להגיע מחלונית
/// התוספים, ממסך ההגדרות או מניהול הכלים), וכשרשימת הכרטיסיות מתחלפת (מעבר
/// בין סביבות עבודה ושחזור בעלייה) — כי כרטיסיה של תוסף שהוסר יכולה לצוץ
/// מסביבת עבודה שלא הייתה פעילה בזמן המחיקה.
///
/// [disabled] — תוספים שהשבתתם נשמרה עכשיו ([newlyDisabledPluginIds]): גם
/// הכרטיסיות שלהם נסגרות (#7883). הסגירה אינה נרשמת בהיסטוריית הסגירות.
void closeUninstalledPluginTabs(
  BuildContext context, {
  Set<String> disabled = const {},
}) {
  final tabsBloc = context.read<TabsBloc>();
  final tabs = tabsBloc.state.tabs;
  final closing = {
    ...orphanedPluginToolTabsForState(
      tabs,
      context.read<PluginSystemBloc>().state,
    ),
    ...pluginToolTabsOf(tabs, disabled),
  };
  for (final tab in closing) {
    tabsBloc.add(RemoveTab(tab, rememberClosed: false));
  }
}

/// הכרטיסיות (ברמה העליונה) של [pluginIds] — אלה שנסגרות בהשבתה או בהסרה.
List<ToolTab> pluginToolTabsOf(
  Iterable<OpenedTab> tabs,
  Set<String> pluginIds,
) => [
  if (pluginIds.isNotEmpty)
    for (final tab in tabs.whereType<ToolTab>())
      if (tab.isPlugin && pluginIds.contains(tab.toolId)) tab,
];

/// תוספים שהבחירה השמורה שלהם עברה ממופעל למושבת בין שתי רשימות טעונות,
/// באותה התקנה. עלייה, טעינה ראשונה ושחזור מגיבוי (התקנה חדשה, מושבתת) אינם
/// מעבר כזה, וגם לא מצב בטוח, שבו השבתה רק שומרת את הבחירה והכרטיסיות
/// נשארות (#7883).
Set<String> newlyDisabledPluginIds(
  PluginSystemState? previous,
  PluginSystemState current,
) {
  if (previous is! PluginSystemLoaded ||
      current is! PluginSystemLoaded ||
      PluginSafeMode.isActive) {
    return const {};
  }
  final wasEnabled = {
    for (final plugin in previous.plugins)
      if (plugin.savedEnabled) plugin.pluginId: plugin,
  };
  return {
    for (final plugin in current.plugins)
      if (!plugin.savedEnabled &&
          (wasEnabled[plugin.pluginId]?.isSameInstallation(plugin) ?? false))
        plugin.pluginId,
  };
}

/// טאבי תוסף שעדיין נושאים את כותרת הגיבוי, ממופים לשם האמיתי של התוסף.
/// טאב שנפתח בזמן שרישום התוספים נטען מקבל "כלי" ונשמר כך עם סביבת העבודה.
Map<ToolTab, String> pluginTabsWithFallbackTitle(
  List<OpenedTab> tabs,
  PluginSystemState pluginState,
) {
  if (pluginState is! PluginSystemLoaded) return const {};
  final titles = {
    for (final plugin in pluginState.plugins)
      plugin.pluginId: ToolCatalogEntry.fromPlugin(plugin).label,
  };
  return {
    for (final tab in tabs.expand(leafPanes).whereType<ToolTab>())
      if (tab.isPlugin &&
          !tab.preserveTitleOnPluginLoad &&
          tab.baseTitle == ToolTab.fallbackTitleFor(tab.toolId) &&
          titles[tab.toolId] != null)
        tab: titles[tab.toolId]!,
  };
}

/// מחליף את כותרת הגיבוי של טאבי תוסף בשם התוסף.
void retitleFallbackPluginTabs(BuildContext context) {
  final tabsBloc = context.read<TabsBloc>();
  pluginTabsWithFallbackTitle(
    tabsBloc.state.tabs,
    context.read<PluginSystemBloc>().state,
  ).forEach((tab, title) => tabsBloc.add(RenameTab(tab, title)));
}

/// הודעת השגיאה המתאימה לסיבת אי-הזמינות.
String toolUnavailableMessage(
  ToolUnavailableReason reason,
  String? name,
  String toolId,
) {
  return switch (reason) {
    ToolUnavailableReason.builtInHidden => ToolsMessages.builtInToolHidden(
      name ?? toolId,
    ),
    ToolUnavailableReason.pluginDisabled => LibraryMessages.pluginDisabled(
      name ?? toolId,
    ),
    ToolUnavailableReason.pluginRequiresInternet =>
      ToolsMessages.pluginRequiresInternet(name ?? toolId),
    ToolUnavailableReason.pluginHeadless => ToolsMessages.pluginIsHeadless(
      name ?? toolId,
    ),
    _ => ToolsMessages.toolNotFound(toolId),
  };
}
