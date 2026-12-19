import 'package:flutter/widgets.dart';
import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:otzaria/core/windowing/app_window_keys.dart';
import 'package:otzaria/plugins/models/installed_plugin.dart';
import 'package:otzaria/plugins/models/plugin_permission_labels.dart';
import 'package:otzaria/settings/services/safer_mode_guard.dart';
import 'package:otzaria/widgets/dialogs/dialogs_exports.dart';

bool canAskPluginRuntimePermission(BuildContext context) =>
    context.mounted &&
    AppWindowKeys.isActiveWindow(context) &&
    !shouldRequireSaferModePassword(context);

/// שואל את המשתמש, בדיאלוג של אוצריא, אם לאשר לתוסף הרשאת פעולה שכבויה
/// בברירת המחדל, ברגע שהתוסף מבקש אותה (issue #6988). `true` = אושר.
Future<bool> askPluginRuntimePermission(
  BuildContext? context,
  InstalledPlugin plugin,
  String permission,
) async {
  if (context == null || !canAskPluginRuntimePermission(context)) return false;
  final info = getPermissionInfo(permission, manifest: plugin.manifest);
  final approved = await showTwoActionsDialog(
    context: context,
    icon: FluentIcons.shield_keyhole_24_regular,
    title: 'התוסף ${plugin.name} מבקש הרשאה',
    content:
        'התוסף מבקש "${info.label}" — לאשר?\n${info.description}.\n'
        'אפשר לשנות זאת בכל עת בהרשאות התוסף.',
    cancelText: 'לא עכשיו',
    confirmText: 'אשר',
  );
  return approved == true &&
      context.mounted &&
      canAskPluginRuntimePermission(context);
}
