import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/material.dart';
import 'package:otzaria/plugins/models/installed_plugin.dart';
import 'package:otzaria/plugins/services/unused_extensions_notifier.dart';
import 'package:otzaria/plugins/utils/plugin_icon_resolver.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/theme/app_tokens.dart';
import 'package:otzaria/widgets/controls/action_buttons.dart';
import 'package:otzaria/widgets/dialogs/app_dialog_frame.dart';
import 'package:otzaria/widgets/dialogs/dialog_teardown.dart';

/// הודעה מרוכזת אחת על כל ההרחבות ב-[plugins]. סגירה בלי בחירה (Escape או
/// לחיצה בחוץ) מחזירה `null` ומשמעה "הזכר לי מאוחר יותר".
Future<UnusedExtensionsChoice?> showUnusedExtensionsDialog(
  BuildContext context,
  List<InstalledPlugin> plugins,
) => showDialogUntilTornDown<UnusedExtensionsChoice>(
  context: context,
  builder: settingsDialogBuilder(
    context,
    (_) => UnusedExtensionsDialog(plugins: plugins),
  ),
);

class UnusedExtensionsDialog extends StatelessWidget {
  const UnusedExtensionsDialog({super.key, required this.plugins});

  final List<InstalledPlugin> plugins;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final single = plugins.length == 1;
    void close(UnusedExtensionsChoice choice) =>
        Navigator.of(context).pop(choice);
    return AppDialogFrame(
      title: context.settingsText(
        single ? 'הרחבה שאינה בשימוש' : 'הרחבות שאינן בשימוש',
      ),
      icon: FluentIcons.puzzle_piece_24_regular,
      scrollable: true,
      scrollBodyWithKeys: true,
      actions: [
        ActionButton.ghost(
          text: context.settingsText(
            single
                ? 'אל תציג שוב עבור הרחבה זו'
                : 'אל תציג שוב עבור הרחבות אלו',
          ),
          onPressed: () => close(UnusedExtensionsChoice.never),
        ),
        ActionButton.neutral(
          text: context.settingsText('הזכר לי מאוחר יותר'),
          onPressed: () => close(UnusedExtensionsChoice.later),
        ),
        ActionButton.recommended(
          autofocus: true,
          text: context.settingsText('ניהול הרחבות'),
          onPressed: () => close(UnusedExtensionsChoice.manage),
        ),
      ],
      child: DefaultTextStyle.merge(
        style:
            theme.dialogTheme.contentTextStyle ??
            theme.textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              context.settingsText(
                single
                    ? 'שמנו לב שההרחבה הבאה לא הייתה בשימוש במהלך 30 ימי השימוש האחרונים שלכם באוצריא.'
                    : 'שמנו לב שההרחבות הבאות לא היו בשימוש במהלך 30 ימי השימוש האחרונים שלכם באוצריא.',
              ),
            ),
            const SizedBox(height: AppTokens.spaceSM),
            for (final plugin in plugins)
              Padding(
                padding: const EdgeInsets.symmetric(
                  vertical: AppTokens.spaceXS,
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      pluginIconFromName(plugin.manifest.toolTabIconName) ??
                          FluentIcons.puzzle_piece_24_regular,
                      size: AppTokens.iconSM,
                      color: cs.primary,
                    ),
                    const SizedBox(width: AppTokens.spaceSM),
                    Expanded(
                      child: Text(
                        plugin.name,
                        style: TextStyle(
                          fontWeight: FontWeight.w600,
                          color: cs.onSurface,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            const SizedBox(height: AppTokens.spaceSM),
            Text(
              context.settingsText(
                'התקנת הרחבות רבות שאינן נחוצות עלולה להכביד על המחשב, להשפיע על ביצועי התוכנה ולפגוע בנוחות ובחוויית השימוש.',
              ),
            ),
            const SizedBox(height: AppTokens.spaceSM),
            Text(
              context.settingsText(
                'מומלץ להסיר הרחבות שאינכם משתמשים בהן ולהשאיר רק את ההרחבות הנחוצות לכם.',
              ),
            ),
          ],
        ),
      ),
    );
  }
}
