import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/core/windowing/app_window_keys.dart';
import 'package:otzaria/core/windowing/multiview/in_process_tab_drop.dart';
import 'package:otzaria/plugins/bloc/plugin_system_bloc.dart';
import 'package:otzaria/plugins/bloc/plugin_system_event.dart';
import 'package:otzaria/plugins/models/installed_plugin.dart';
import 'package:otzaria/plugins/models/plugin_valid_permissions.dart';
import 'package:otzaria/plugins/services/plugin_unsaved_changes_registry.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/services/safer_mode_guard.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/models/tab.dart';
import 'package:otzaria/tabs/models/tool_tab.dart';
import 'package:otzaria/tabs/utils/confirm_close_tabs.dart';
import 'package:otzaria/tools/open_tool_tab.dart';
import 'package:otzaria/utils/file/file_picker_dialog_options.dart';
import 'package:otzaria/widgets/dialogs/dialogs_exports.dart';
import 'package:otzaria/workspaces/bloc/workspace_bloc.dart';
import 'package:path/path.dart' as p;

bool _pickingPluginArchive = false;

/// פותח בורר מערכת להתקנת תוסף. מחזיר אם נפתחה בקשה, גם אם המשתמש ביטל.
Future<bool> pickAndInstallPluginArchive(
  BuildContext context, {
  bool requestedByPlugin = false,
  VoidCallback? checkRequestAccess,
}) async {
  if (!context.mounted || _pickingPluginArchive) return false;
  final settings = context.read<SettingsBloc>();
  if (requestedByPlugin &&
      (settings.state.protectedModeEnabled ||
          View.maybeOf(context) == null ||
          ModalRoute.of(context)?.isCurrent != true)) {
    return false;
  }

  _pickingPluginArchive = true;
  try {
    if (!requestedByPlugin &&
        (!await verifySaferModePassword(context) || !context.mounted)) {
      return false;
    }
    final selection = await withFilePickerOwner(
      context,
      (picker) async {
        if (requestedByPlugin &&
            (settings.state.protectedModeEnabled ||
                ModalRoute.of(context)?.isCurrent != true)) {
          return null;
        }
        final result = await picker.pickFile(
          type: FileType.custom,
          allowedExtensions: const ['otzplugin'],
          windowsOptions: modalWindowsOptions(context),
          linuxOptions: kModalLinuxOptions,
        );
        checkRequestAccess?.call();
        // תוצאת null מהבורר היא ביטול; null מהעטיפה מציין שאין חלון בעלים.
        return (path: result?.path);
      },
      directoryPurpose: 'plugins.install',
      checkAccess: checkRequestAccess,
    );
    if (selection == null) return false;
    final selectedPath = selection.path;
    if (selectedPath != null &&
        context.mounted &&
        (!requestedByPlugin ||
            (!settings.state.protectedModeEnabled &&
                p.extension(selectedPath).toLowerCase() == '.otzplugin'))) {
      context.read<PluginSystemBloc>().add(
        requestedByPlugin
            ? InstallPluginRequested.fromPluginPicker(selectedPath)
            : InstallPluginRequested(selectedPath, isUserInitiated: true),
      );
    }
    return true;
  } catch (error, stackTrace) {
    if (!requestedByPlugin) rethrow;
    debugPrintStack(
      label: 'Plugin archive picker failed: $error',
      stackTrace: stackTrace,
    );
    return false;
  } finally {
    _pickingPluginArchive = false;
  }
}

const String _networkLocalhostPermission = 'network.localhost';

/// פעולות על תוסף בודד — משותפות לפאנל הצד וללוח ניהול הכלים בהגדרות.
/// (דיאלוג ההרשאות והמחיקה משותפים ב-plugin_settings_screen.dart).

/// מחליף את מצב הצגת [plugin] בלשונית הכלים (הסתרה/הצגה).
void togglePluginShowInTools(BuildContext context, InstalledPlugin plugin) {
  context.read<PluginSystemBloc>().add(
    SetPluginShowInToolsRequested(
      pluginId: plugin.pluginId,
      showInTools: !plugin.showInTools,
    ),
  );
}

/// מחליף את הצמדת [plugin] לסרגל הניווט הראשי (הצמדה/הסרה).
void togglePluginPinnedToNavRail(BuildContext context, InstalledPlugin plugin) {
  final bloc = context.read<PluginSystemBloc>();
  bloc.add(
    plugin.pinnedToNavRail
        ? UnpinPluginFromNavRailRequested(plugin.pluginId)
        : PinPluginToNavRailRequested(plugin.pluginId),
  );
}

/// מה השבתת [plugins] או הסרתם תסגור (#7883): הכרטיסיות שלהם בחלון הזה (גם
/// מוצמדות ובתוך טאב מפוצל), בחלונות האחרים של התוכנה, ובשולחנות העבודה
/// השמורים (כולל הפעיל המקובע). כל מסלולי ההשבתה וההסרה שואלים כאן לפני
/// שהם ממשיכים.
typedef PluginTabsToClose = ({
  /// נמצאה לפחות כרטיסייה אחת שתיסגר.
  bool hasTabs,

  /// לא ניתן היה לקרוא את השולחנות השמורים; ייתכן שיש בהם כרטיסיות.
  bool savedUnknown,

  /// כרטיסיות פתוחות (בכל חלון) שהתוסף דיווח בהן על שינויים שלא נשמרו.
  List<UnsavedTabEntry> unsaved,
});

Future<PluginTabsToClose> pluginTabsToClose(
  BuildContext context,
  Iterable<InstalledPlugin> plugins,
) async {
  final ids = plugins.map((p) => p.pluginId).toSet();
  if (ids.isEmpty) {
    return (
      hasTabs: false,
      savedUnknown: false,
      unsaved: const <UnsavedTabEntry>[],
    );
  }
  final live = _livePluginTabs(context, ids);
  final unsaved = unsavedPluginTabs(live);
  if (live.isNotEmpty) {
    return (hasTabs: true, savedUnknown: false, unsaved: unsaved);
  }
  final workspaces = context.read<WorkspaceBloc?>();
  if (workspaces == null) {
    return (hasTabs: false, savedUnknown: false, unsaved: unsaved);
  }
  try {
    final saved = await workspaces.savedWorkspaces();
    final inSaved = pluginToolTabsOf(saved.expand((w) => w.tabs), ids);
    return (hasTabs: inSaved.isNotEmpty, savedUnknown: false, unsaved: unsaved);
  } catch (_) {
    // "לא ידוע" אינו "אין": בלי אזהרה, הגיזום המאוחר היה מוחק כרטיסייה
    // שמורה בלי שהמשתמש אישר.
    return (hasTabs: false, savedUnknown: true, unsaved: unsaved);
  }
}

/// הכרטיסיות של [ids] בכל חלונות התוכנה, בקריאה סינכרונית: כל החלונות הם
/// views של אותו isolate.
List<OpenedTab> _livePluginTabs(BuildContext context, Set<String> ids) =>
    pluginToolTabsOf([
      ...InProcessTabDrops.current.openTabsOfOtherWindows(
        AppWindowKeys.of(context).id,
      ),
      ...?context.read<TabsBloc?>()?.state.tabs,
    ], ids);

/// האם יש עכשיו, בחלון כלשהו, עריכה בכרטיסייה של [plugins] שלא הוצגה
/// באזהרה ([openPluginTabsNote]). נבדק מיד לפני שליחת ההשבתה או ההסרה, באותו
/// צעד סינכרוני: עריכה כזו = אזהרה חדשה במקום השבתה.
bool hasUnshownPluginEdits(
  BuildContext context,
  Iterable<InstalledPlugin> plugins,
) {
  final registry = PluginUnsavedChangesRegistry.instance;
  return unsavedPluginTabs(
    _livePluginTabs(context, plugins.map((p) => p.pluginId).toSet()),
  ).any((entry) {
    final pane = entry.tab as ToolTab;
    return !registry.mayCloseForPluginClosure((
      pluginId: pane.toolId,
      instanceId: pane.instanceId,
    ));
  });
}

/// האם השבתת [plugins] או הסרתם תסגור כרטיסיות ([pluginTabsToClose]).
Future<bool> hasOpenPluginTabs(
  BuildContext context,
  Iterable<InstalledPlugin> plugins,
) async {
  final found = await pluginTabsToClose(context, plugins);
  return found.hasTabs || found.savedUnknown;
}

/// השורות שמזהירות בדיאלוג השבתה או הסרה ש-[plugins] יסגרו כרטיסיות, או
/// null כשאין מה לסגור. כרטיסייה עם שינויים שלא נשמרו מופיעה עם ההודעה
/// שהתוסף מסר, כמו בכל סגירה אחרת של כרטיסייה כזו.
Future<String?> openPluginTabsNote(
  BuildContext context,
  List<InstalledPlugin> plugins,
) async {
  final found = await pluginTabsToClose(context, plugins);
  if (!context.mounted) return null;
  // מה שמוצג כאן הוא מה שהמשתמש מאשר לסגור.
  PluginUnsavedChangesRegistry.instance.markShownForClosing([
    for (final entry in found.unsaved)
      if (entry.tab case final ToolTab pane)
        (pluginId: pane.toolId, instanceId: pane.instanceId),
  ]);
  if (!found.hasTabs && !found.savedUnknown) return null;
  return [
    if (found.savedUnknown)
      context.settingsText(
        'לא ניתן לקרוא את שולחנות העבודה השמורים. אם יש בהם כרטיסיות של התוסף, הן ייסגרו.',
      )
    else if (plugins.length == 1)
      context.settingsText(
        'שים לב: נמצאו כרטיסיות פתוחות של התוסף "{name}". הן ייסגרו.',
        args: {'name': plugins.single.name},
      )
    else
      context.settingsText(
        'שים לב: נמצאו כרטיסיות פתוחות של התוספים שנבחרו. הן ייסגרו.',
      ),
    if (found.unsaved.isNotEmpty) ...[
      unsavedChangesDialogContent(found.unsaved),
      unsavedChangesDialogSubtitle,
    ],
  ].join('\n');
}

/// שואל לפני השבתת [plugins] שיש להן כרטיסיות פתוחות, שייסגרו. בלי כרטיסיות
/// פתוחות אין שאלה. מחזיר אם להמשיך בהשבתה.
Future<bool> confirmDisablingPluginsWithOpenTabs(
  BuildContext context,
  List<InstalledPlugin> plugins,
) => _confirmClosingPluginTabs(
  context,
  plugins,
  title: context.settingsText(
    plugins.length == 1 ? 'להשבית את התוסף?' : 'להשבית את התוספים?',
  ),
  confirmText: context.settingsText('השבת'),
);

/// כמו [confirmDisablingPluginsWithOpenTabs], לפני הסרת תוסף פיתוח (ניתוק
/// התיקייה, בלי מחיקת קבצים).
Future<bool> confirmDetachingPluginWithOpenTabs(
  BuildContext context,
  InstalledPlugin plugin,
) => _confirmClosingPluginTabs(
  context,
  [plugin],
  title: context.settingsText('להסיר את התוסף?'),
  confirmText: context.settingsText('הסר'),
);

Future<bool> _confirmClosingPluginTabs(
  BuildContext context,
  List<InstalledPlugin> plugins, {
  required String title,
  required String confirmText,
}) async {
  while (true) {
    final note = await openPluginTabsNote(context, plugins);
    if (!context.mounted) return false;
    if (note == null) return true;
    final confirmed = await showWarningDialog(
      context: context,
      title: title,
      content: note,
      cancelText: context.settingsText('ביטול'),
      confirmText: confirmText,
    );
    if (confirmed != true || !context.mounted) return false;
    // עריכה שהתחילה בזמן שהדיאלוג היה פתוח: שואלים שוב, איתה.
    if (!hasUnshownPluginEdits(context, plugins)) return true;
  }
}

/// מחליף את מצב הפעילות של [plugin] (השבתה/הפעלה). השבתה של תוסף עם כרטיסיות
/// פתוחות מחכה לאישור המשתמש, כי היא סוגרת אותן.
Future<void> togglePluginEnabled(
  BuildContext context,
  InstalledPlugin plugin,
) async {
  final bloc = context.read<PluginSystemBloc>();
  if (!plugin.savedEnabled) {
    bloc.add(EnablePluginRequested(plugin.pluginId));
    return;
  }
  if (!await confirmDisablingPluginsWithOpenTabs(context, [plugin]) ||
      !context.mounted ||
      bloc.isClosed) {
    return;
  }
  bloc.add(DisablePluginRequested(plugin.pluginId));
}

/// מחליף גישה לרשת עבור [plugin] (רק בהרשאות הרשת שהתוסף מצהיר עליהן).
void togglePluginNetworkAccess(BuildContext context, InstalledPlugin plugin) {
  final granted = !plugin.networkAccessGranted;
  final bloc = context.read<PluginSystemBloc>();
  for (final permission in const [
    pluginNetworkAccessPermission,
    _networkLocalhostPermission,
  ]) {
    if (!plugin.manifest.permissions.contains(permission)) continue;
    bloc.add(
      SetPluginPermissionRequested(
        pluginId: plugin.pluginId,
        permission: permission,
        granted: granted,
      ),
    );
  }
}

/// מחליף טעינה אוטומטית בעליית האפליקציה עבור [plugin].
void togglePluginRunOnStartup(BuildContext context, InstalledPlugin plugin) {
  context.read<PluginSystemBloc>().add(
    SetPluginPermissionRequested(
      pluginId: plugin.pluginId,
      permission: pluginRunOnStartupPermission,
      granted: !plugin.runOnStartupGranted,
    ),
  );
}

/// מחשב את סדר מזהי התוספים לאחר גרירת [sourceId] אל מיקום [targetId].
/// פועל על *כל* התוספים (כולל מוסתרים) כדי לא לייצר ערכי סדר כפולים.
List<String> reorderedPluginIds(
  List<InstalledPlugin> allPlugins,
  String sourceId,
  String targetId,
) {
  final ids = allPlugins.map((p) => p.pluginId).toList();
  if (sourceId == targetId) return ids;
  final sourceIdx = ids.indexOf(sourceId);
  final targetIdx = ids.indexOf(targetId);
  if (sourceIdx < 0 || targetIdx < 0) return ids;
  final src = ids.removeAt(sourceIdx);
  ids.insert(targetIdx, src);
  return ids;
}
