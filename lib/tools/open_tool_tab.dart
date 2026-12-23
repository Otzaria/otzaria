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
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_event.dart';
import 'package:otzaria/tabs/models/combined_tab.dart';
import 'package:otzaria/tabs/models/tab.dart';
import 'package:otzaria/tabs/models/tool_tab.dart';
import 'package:otzaria/tools/tool_catalog_entry.dart';
import 'package:otzaria/tools/tool_query.dart';
import 'package:otzaria/workspaces/bloc/workspace_bloc.dart';
import 'package:otzaria/workspaces/bloc/workspace_event.dart';

export 'package:otzaria/tabs/models/tool_tab.dart'
    show
        kMaxPluginToolInstances,
        openToolInstanceCount,
        hasRoomForPluginInstance;

/// פותח כלי ככרטיסיה במסך העיון.
///
/// כלי שכבר פתוח ממוקד (dedupeKey) ומקבל את [query]; מופע נוסף של תוסף נפתח
/// דרך [openPluginToolInstanceById].
void openToolTab(
  BuildContext context,
  ToolCatalogEntry entry, {
  ToolQuery? query,
}) {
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
      openToolTab(context, entry, query: query);
    case ToolUnavailable(reason: ToolUnavailableReason.loading):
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

/// הכרטיסיות הפתוחות של תוספים שאינם ב-[installedPluginIds].
///
/// מחיקת תוסף או השבתתו חייבות לסגור את הכרטיסיות שלו, גם מוצמדות — אחרת
/// נשארת כרטיסיה עם "הכלי אינו זמין" או "התוסף מושבת" שהמשתמש צריך לסגור
/// ידנית (#7883). כולל חלוניות בתוך טאב מפוצל.
List<ToolTab> orphanedPluginToolTabs(
  List<OpenedTab> tabs,
  Iterable<String> installedPluginIds,
) {
  final installed = installedPluginIds.toSet();
  return tabs
      .expand(leafPanes)
      .whereType<ToolTab>()
      .where((tab) => tab.isPlugin && !installed.contains(tab.toolId))
      .toList();
}

/// הכרטיסיות הפתוחות של התוספים [pluginIds], גם מוצמדות וגם חלוניות בתוך טאב
/// מפוצל — אלה שהשבתת התוספים או הסרתם תסגור.
List<ToolTab> pluginToolTabsOf(
  Iterable<OpenedTab> tabs,
  Iterable<String> pluginIds,
) {
  final ids = pluginIds.toSet();
  return tabs
      .expand(leafPanes)
      .whereType<ToolTab>()
      .where((tab) => tab.isPlugin && ids.contains(tab.toolId))
      .toList();
}

/// התוספים שהכרטיסיות שלהם נשארות פתוחות: מותקנים ושהמשתמש לא השבית. תוסף
/// שמושבת רק בגלל מצב בטוח (`savedEnabled` אמת) או מוסתר מהכלים שומר על
/// הכרטיסיות שלו.
///
/// כל עוד הרשימה עדיין נטענת מוחזר null: באותו רגע אין דרך לדעת מה מותקן,
/// וסגירה הייתה מוחקת כרטיסיות תקינות — למשל בעלייה, כשהכרטיסיות משוחזרות
/// לפני שרישום התוספים נקרא.
Set<String>? keptPluginIdsForState(PluginSystemState pluginState) =>
    pluginState is PluginSystemLoaded
    ? {
        for (final plugin in pluginState.plugins)
          if (plugin.savedEnabled) plugin.pluginId,
      }
    : null;

/// כמו [orphanedPluginToolTabs], לפי מצב מערכת התוספים ([keptPluginIdsForState]).
List<ToolTab> orphanedPluginToolTabsForState(
  List<OpenedTab> tabs,
  PluginSystemState pluginState,
) {
  final kept = keptPluginIdsForState(pluginState);
  if (kept == null) return const [];
  return orphanedPluginToolTabs(tabs, kept);
}

/// סוגר כרטיסיות של תוספים שהוסרו או הושבתו — המקום היחיד שסוגר אותן (#7883).
///
/// נקרא בכל חלון משני כיוונים: כשרשימת התוספים משתנה (השבתה או הסרה, גם
/// מחלון אחר — ראו `PluginRegistryRepository.groupChanges`), וכשרשימת
/// הכרטיסיות מתחלפת (מעבר בין סביבות עבודה ושחזור בעלייה). סוגר את הכרטיסיות
/// החיות (גם מוצמדות וחלוניות בטאב מפוצל) בלי לרשום אותן בהיסטוריית הסגירות,
/// מוציא מההיסטוריה רשומות ישנות של אותם תוספים, ומוציא אותן גם משולחנות
/// העבודה השמורים — כדי שהפעלה מחדש של התוסף לא תחזיר אותן.
///
/// [pluginsRemoved]: תוסף יצא עכשיו מהרשימה (הושבת או הוסר), ולכן גם בלי
/// כרטיסייה חיה שלו ייתכן שנשארה לו רשומה בהיסטוריית הסגירות.
void closeUninstalledPluginTabs(
  BuildContext context, {
  bool pluginsRemoved = false,
}) {
  final kept = keptPluginIdsForState(context.read<PluginSystemBloc>().state);
  if (kept == null) return;
  final tabsBloc = context.read<TabsBloc>();
  if (pluginsRemoved ||
      orphanedPluginToolTabs(tabsBloc.state.tabs, kept).isNotEmpty) {
    tabsBloc.add(PrunePluginTabs(kept));
  }
  final workspaces = context.read<WorkspaceBloc?>();
  if (workspaces != null &&
      workspaces.state.workspaces.any(
        (w) => orphanedPluginToolTabs(w.tabs, kept).isNotEmpty,
      )) {
    workspaces.add(PrunePluginTabsFromWorkspaces(kept));
  }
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
