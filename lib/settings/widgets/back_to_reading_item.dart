import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/material.dart';
import 'package:otzaria/navigation/utils/leave_settings.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/shortcuts/shortcut_helper.dart';
import 'package:otzaria/shortcuts/shortcut_validator.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/widgets/layout/app_card.dart';

/// כפתור "חזרה לקריאה" בראש ההגדרות, עם קיצור המקשים בטולטיפ.
class BackToReadingItem extends StatelessWidget {
  const BackToReadingItem({super.key});

  @override
  Widget build(BuildContext context) {
    final shortcut =
        ShortcutValidator.getShortcutValue(
          'key-shortcut-open-reading-screen',
        ) ??
        '';
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final item = Semantics(
      button: true,
      child: Material(
        color: AppSurfaces.backButtonFill(cs),
        shape: AppCard.shape(cs),
        child: InkWell(
          onTap: () => leaveSettings(context),
          customBorder: AppCard.shape(cs),
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: AppTokens.spaceSMD,
              vertical: AppTokens.spaceSM,
            ),
            child: Row(
              children: [
                // תא 24 סביב אייקון 20: החץ והמילים מעל הטורים של SidebarNavItem.
                SizedBox.square(
                  dimension: AppTokens.spaceLG,
                  child: Icon(
                    FluentIcons.arrow_left_24_regular,
                    size: AppTokens.iconMD,
                    color: cs.onSecondaryContainer,
                  ),
                ),
                const SizedBox(width: AppTokens.spaceSM),
                Expanded(
                  child: Text(
                    context.settingsText('חזרה לקריאה'),
                    style: theme.textTheme.labelLarge?.copyWith(
                      fontWeight: FontWeight.w600,
                      color: cs.onSecondaryContainer,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (shortcut.isEmpty) return item;
    return Tooltip(
      message: ShortcutHelper.formatShortcutForDisplay(shortcut),
      child: item,
    );
  }
}
