import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/core/windowing/app_window_keys.dart';
import 'package:otzaria/core/windowing/multiview/in_process_tab_drop.dart';
import 'package:otzaria/plugins/bloc/plugin_system_bloc.dart';
import 'package:otzaria/plugins/bloc/plugin_system_event.dart';
import 'package:otzaria/plugins/models/installed_plugin.dart';
import 'package:otzaria/plugins/models/plugin_valid_permissions.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/services/safer_mode_guard.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/models/tab.dart';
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

/// האם פתוחות כרטיסיות של [plugins] — בחלון הזה (גם מוצמדות ובתוך טאב
/// מפוצל), בחלון אחר של התוכנה, או בשולחן עבודה שמור. השבתת התוסף או הסרתו
/// סוגרות את כולן ([closeUninstalledPluginTabs]), ולכן כל מסלולי ההשבתה
/// וההסרה שואלים כאן לפני שהם ממשיכים (#7883).
bool hasOpenPluginTabs(
  BuildContext context,
  Iterable<InstalledPlugin> plugins,
) {
  final ids = plugins.map((p) => p.pluginId).toSet();
  if (ids.isEmpty) return false;
  final tabs = <OpenedTab>[
    ...InProcessTabDrops.current.openTabsOfOtherWindows(
      AppWindowKeys.of(context).id,
    ),
  ];
  try {
    tabs.addAll(context.read<TabsBloc>().state.tabs);
  } on ProviderNotFoundException {
    // מסך מחוץ לחלון ראשי: נבדקים רק החלונות והשולחנות.
  }
  try {
    final workspaces = context.read<WorkspaceBloc>().state;
    // השולחן הפעיל של החלון הזה כבר נבדק בכרטיסיות החיות שלו.
    tabs.addAll(
      workspaces.workspaces
          .where((w) => w.id != workspaces.activeWorkspaceId)
          .expand((w) => w.tabs),
    );
  } on ProviderNotFoundException {
    // בלי סביבות עבודה נבדקות רק הכרטיסיות הפתוחות.
  }
  return pluginToolTabsOf(tabs, ids).isNotEmpty;
}

/// השורה שמזהירה בדיאלוג השבתה או הסרה ש-[plugins] יסגרו כרטיסיות פתוחות, או
/// null כשאין להם כרטיסיות פתוחות ([hasOpenPluginTabs]).
String? openPluginTabsNote(
  BuildContext context,
  List<InstalledPlugin> plugins,
) {
  if (!hasOpenPluginTabs(context, plugins)) return null;
  return plugins.length == 1
      ? context.settingsText(
          'שים לב: נמצאו כרטיסיות פתוחות של התוסף "{name}". הן ייסגרו.',
          args: {'name': plugins.single.name},
        )
      : context.settingsText(
          'שים לב: נמצאו כרטיסיות פתוחות של התוספים שנבחרו. הן ייסגרו.',
        );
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
  final note = openPluginTabsNote(context, plugins);
  if (note == null) return true;
  final confirmed = await showWarningDialog(
    context: context,
    title: title,
    content: note,
    cancelText: context.settingsText('ביטול'),
    confirmText: confirmText,
  );
  return confirmed == true;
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
  if (!await confirmDisablingPluginsWithOpenTabs(context, [plugin])) return;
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
