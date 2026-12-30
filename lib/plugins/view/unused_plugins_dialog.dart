import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/material.dart';
import 'package:otzaria/plugins/models/installed_plugin.dart';
import 'package:otzaria/plugins/models/plugin_store_trust.dart';
import 'package:otzaria/plugins/services/plugin_usage_tracker.dart';
import 'package:otzaria/plugins/services/unused_plugins_notifier.dart';
import 'package:otzaria/plugins/utils/plugin_icon_resolver.dart';
import 'package:otzaria/plugins/utils/plugin_last_used_text.dart';
import 'package:otzaria/plugins/view/widgets/plugin_trust_dot.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/theme/app_tokens.dart';
import 'package:otzaria/widgets/controls/action_buttons.dart';
import 'package:otzaria/widgets/dialogs/app_dialog_frame.dart';
import 'package:otzaria/widgets/dialogs/dialog_teardown.dart';

/// הודעה מרוכזת אחת על כל התוספים וההרחבות ב-[plugins], עם אפשרות להסיר את
/// כולם או את מי שנשאר מסומן. סגירה בלי בחירה (Escape או לחיצה בחוץ) מחזירה
/// `null` ומשמעה "הזכר לי מאוחר יותר".
///
/// [onRemove] מבקש אישור ומסיר; `false` כשהמשתמש ביטל, וההודעה נשארת פתוחה.
Future<UnusedPluginsChoice?> showUnusedPluginsDialog(
  BuildContext context,
  List<InstalledPlugin> plugins, {
  required PluginTrustMark Function(InstalledPlugin plugin) trustMarkOf,
  required Future<bool> Function(List<InstalledPlugin> plugins) onRemove,
}) => showDialogUntilTornDown<UnusedPluginsChoice>(
  context: context,
  builder: settingsDialogBuilder(
    context,
    (_) => UnusedPluginsDialog(
      plugins: plugins,
      trustMarkOf: trustMarkOf,
      onRemove: onRemove,
    ),
  ),
);

class UnusedPluginsDialog extends StatefulWidget {
  const UnusedPluginsDialog({
    super.key,
    required this.plugins,
    required this.trustMarkOf,
    required this.onRemove,
  });

  final List<InstalledPlugin> plugins;
  final PluginTrustMark Function(InstalledPlugin plugin) trustMarkOf;
  final Future<bool> Function(List<InstalledPlugin> plugins) onRemove;

  @override
  State<UnusedPluginsDialog> createState() => _UnusedPluginsDialogState();
}

class _UnusedPluginsDialogState extends State<UnusedPluginsDialog> {
  late final Set<String> _selected = {
    for (final plugin in widget.plugins) plugin.pluginId,
  };

  bool get _single => widget.plugins.length == 1;

  /// תוסף מאומת נקרא "תוסף" וכל השאר "הרחבה", כמו במסך הכלים.
  ({String title, String intro}) get _texts {
    final verified = widget.plugins
        .where((p) => widget.trustMarkOf(p) == PluginTrustMark.verified)
        .length;
    return switch ((_single, verified)) {
      (true, 1) => (
        title: 'תוסף שאינו בשימוש',
        intro: 'שמנו לב שהתוסף הבא לא היה בשימוש במהלך 30 ימי השימוש האחרונים שלכם באוצריא.',
      ),
      (true, _) => (
        title: 'הרחבה שאינה בשימוש',
        intro: 'שמנו לב שההרחבה הבאה לא הייתה בשימוש במהלך 30 ימי השימוש האחרונים שלכם באוצריא.',
      ),
      (_, 0) => (
        title: 'הרחבות שאינן בשימוש',
        intro: 'שמנו לב שההרחבות הבאות לא היו בשימוש במהלך 30 ימי השימוש האחרונים שלכם באוצריא.',
      ),
      _ when verified == widget.plugins.length => (
        title: 'תוספים שאינם בשימוש',
        intro: 'שמנו לב שהתוספים הבאים לא היו בשימוש במהלך 30 ימי השימוש האחרונים שלכם באוצריא.',
      ),
      _ => (
        title: 'תוספים והרחבות שאינם בשימוש',
        intro: 'שמנו לב שהתוספים וההרחבות הבאים לא היו בשימוש במהלך 30 ימי השימוש האחרונים שלכם באוצריא.',
      ),
    };
  }

  String _removeLabel(BuildContext context) {
    if (_single) return context.settingsText('הסר');
    return _selected.length == widget.plugins.length
        ? context.settingsText('הסר את כולם')
        : context.settingsText(
            'הסר מסומנים ({count})',
            args: {'count': _selected.length},
          );
  }

  Future<void> _remove() async {
    final removed = await widget.onRemove([
      for (final plugin in widget.plugins)
        if (_selected.contains(plugin.pluginId)) plugin,
    ]);
    if (removed && mounted) _close(UnusedPluginsChoice.removed);
  }

  void _close(UnusedPluginsChoice choice) => Navigator.of(context).pop(choice);

  void _toggle(String pluginId, bool selected) => setState(
    () => selected ? _selected.add(pluginId) : _selected.remove(pluginId),
  );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final texts = _texts;
    return AppDialogFrame(
      title: context.settingsText(texts.title),
      icon: FluentIcons.puzzle_piece_24_regular,
      scrollable: true,
      // ברשימה עם תיבות סימון החיצים עוברים ביניהן.
      scrollBodyWithKeys: _single,
      actions: [
        ActionButton.ghost(
          text: context.settingsText(
            _single ? 'אל תציג שוב עבור פריט זה' : 'אל תציג שוב עבור אלו',
          ),
          onPressed: () => _close(UnusedPluginsChoice.never),
        ),
        ActionButton.neutral(
          autofocus: true,
          text: context.settingsText('הזכר לי מאוחר יותר'),
          onPressed: () => _close(UnusedPluginsChoice.later),
        ),
        ActionButton.warning(
          text: _removeLabel(context),
          onPressed: _selected.isEmpty ? null : _remove,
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
            Text(context.settingsText(texts.intro)),
            const SizedBox(height: AppTokens.spaceSM),
            for (final plugin in widget.plugins) _row(context, plugin),
            const SizedBox(height: AppTokens.spaceXS),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: ActionButton.inline(
                text: context.settingsText('פתח בניהול התוספים'),
                onPressed: () => _close(UnusedPluginsChoice.manage),
              ),
            ),
            const SizedBox(height: AppTokens.spaceSM),
            Text(
              context.settingsText(
                'התקנת תוספים והרחבות רבים שאינם נחוצים עלולה להכביד על המחשב, להשפיע על ביצועי התוכנה ולפגוע בנוחות ובחוויית השימוש.',
              ),
            ),
            const SizedBox(height: AppTokens.spaceSM),
            Text(
              context.settingsText(
                'מומלץ להסיר את מה שאינכם משתמשים בו ולהשאיר רק את מה שנחוץ לכם.',
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _row(BuildContext context, InstalledPlugin plugin) {
    final cs = Theme.of(context).colorScheme;
    final lastUsed = PluginUsageTracker.instance.lastUsedOf(plugin.pluginId);
    final icon = Icon(
      pluginIconFromName(plugin.manifest.toolTabIconName) ??
          FluentIcons.puzzle_piece_24_regular,
      size: AppTokens.iconSM,
      color: cs.primary,
    );
    final title = Row(
      children: [
        if (!_single) ...[icon, const SizedBox(width: AppTokens.spaceSM)],
        Flexible(
          child: Text(
            plugin.name,
            style: TextStyle(fontWeight: FontWeight.w600, color: cs.onSurface),
          ),
        ),
        PluginTrustDot(mark: widget.trustMarkOf(plugin)),
      ],
    );
    final subtitle = lastUsed == null
        ? null
        : Text(pluginLastUsedText(context, lastUsed));
    if (_single) {
      return ListTile(
        dense: true,
        contentPadding: EdgeInsets.zero,
        leading: icon,
        title: title,
        subtitle: subtitle,
      );
    }
    return CheckboxListTile(
      dense: true,
      contentPadding: EdgeInsets.zero,
      controlAffinity: ListTileControlAffinity.leading,
      value: _selected.contains(plugin.pluginId),
      onChanged: (value) => _toggle(plugin.pluginId, value ?? false),
      title: title,
      subtitle: subtitle,
    );
  }
}
