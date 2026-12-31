import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/material.dart';
import 'package:otzaria/navigation/utils/leave_settings.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/shortcuts/shortcut_helper.dart';
import 'package:otzaria/shortcuts/shortcut_validator.dart';
import 'package:otzaria/widgets/navigation/sidebar_nav_item.dart';

/// "חזרה לקריאה" בראש לשוניות ההגדרות, עם קיצור המקשים בטולטיפ.
class BackToReadingItem extends StatelessWidget {
  const BackToReadingItem({super.key});

  @override
  Widget build(BuildContext context) {
    final shortcut =
        ShortcutValidator.getShortcutValue(
          'key-shortcut-open-reading-screen',
        ) ??
        '';
    final item = SidebarNavItem(
      icon: FluentIcons.arrow_left_24_regular,
      label: context.settingsText('חזרה לקריאה'),
      isSelected: false,
      onTap: () => leaveSettings(context),
    );
    if (shortcut.isEmpty) return item;
    return Tooltip(
      message: ShortcutHelper.formatShortcutForDisplay(shortcut),
      child: item,
    );
  }
}
