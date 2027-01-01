import 'package:flutter/widgets.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/core/windowing/app_window_keys.dart';
import 'package:otzaria/plugins/plugin_constants.dart';
import 'package:otzaria/plugins/services/plugin_unsaved_changes_registry.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/models/combined_tab.dart';
import 'package:otzaria/tabs/models/tab.dart';
import 'package:otzaria/tabs/models/tool_tab.dart';
import 'package:otzaria/tools/open_tool_tab.dart';
import 'package:otzaria/widgets/dialogs/dialogs_exports.dart';

/// מה שנסגר כשמשביתים או מסירים תוספים (#7883): הכרטיסיות שלהם בכל החלונות,
/// והמופעים שדיווחו על שינויים שלא נשמרו.
typedef PluginTabsToClose = ({
  List<ToolTab> tabs,
  Map<PluginInstanceKey, String> unsaved,
});

/// אוסף מכל החלונות הפתוחים את מה ש-[pluginIds] ישאירו מאחור. המאגר של
/// השינויים שלא נשמרו משותף לכל החלונות.
PluginTabsToClose pluginTabsToClose(
  BuildContext context,
  Set<String> pluginIds, {
  PluginUnsavedChangesRegistry? registry,
}) {
  final reg = registry ?? PluginUnsavedChangesRegistry.instance;
  final tabs = <OpenedTab>{
    ...?context.read<TabsBloc?>()?.state.tabs,
    for (final window in AppWindowKeys.registered)
      if (window.navigator.currentContext case final other? when other.mounted)
        ...?other.read<TabsBloc?>()?.state.tabs,
  };
  final titles = {
    for (final pane in tabs.expand(leafPanes))
      if (pane is ToolTab && pane.isPlugin)
        (pluginId: pane.toolId, instanceId: pane.instanceId): pane.title,
  };
  final unsaved = <PluginInstanceKey, String>{};
  for (final pluginId in pluginIds) {
    for (final key in reg.instancesOf(pluginId)) {
      unsaved[key] = [
        'ב"${titles[key] ?? pluginId}" יש שינויים שלא נשמרו.',
        ?reg.messageFor(key),
      ].join('\n');
    }
  }
  return (tabs: pluginToolTabsOf(tabs, pluginIds), unsaved: unsaved);
}

/// שורות האזהרה, או מחרוזת ריקה כשאין מה לסגור.
String pluginTabsToCloseText(PluginTabsToClose found) => [
  if (found.tabs.isNotEmpty) ...[
    'נמצאו כרטיסיות פתוחות של התוסף, הן ייסגרו:',
    for (final tab in found.tabs) '• ${tab.title}',
  ],
  ...found.unsaved.values,
].join('\n');

/// אזהרה אחת לפני השבתה או ניתוק: מחזירה את המופעים הלא-שמורים שהמשתמש ראה
/// ואישר, או `null` אם ביטל. בלי כרטיסיות ובלי שינויים אין דיאלוג.
Future<Set<PluginInstanceKey>?> confirmClosePluginTabs(
  BuildContext context,
  Set<String> pluginIds,
) async {
  final found = pluginTabsToClose(context, pluginIds);
  if (found.tabs.isEmpty && found.unsaved.isEmpty) return const {};
  final confirmed = await showWarningDialog(
    context: context,
    title: 'כרטיסיות פתוחות',
    content: pluginTabsToCloseText(found),
    subtitle: found.unsaved.isEmpty ? null : 'השינויים שלא נשמרו יימחקו',
    confirmText: 'המשך',
  );
  return confirmed == true ? found.unsaved.keys.toSet() : null;
}
