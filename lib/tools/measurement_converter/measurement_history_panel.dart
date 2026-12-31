import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/material.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/tools/measurement_converter/measurement_history_store.dart';
import 'package:otzaria/utils/link_helpers.dart';
import 'package:otzaria/utils/text/copy_utils.dart';
import 'package:otzaria/widgets/controls/app_icon_button.dart';
import 'package:otzaria/widgets/controls/copy_feedback.dart';
import 'package:otzaria/widgets/feedback/otzaria_empty_state.dart';
import 'package:otzaria/widgets/layout/app_card.dart';
import 'package:otzaria/widgets/layout/scroll_edge_shadow.dart';
import 'package:otzaria/widgets/text/app_section_label.dart';
import 'package:otzaria_icons/otzaria_icons.dart';

/// תוכן חלונית ההיסטוריה של מדות ושיעורים. לחיצה על חישוב פותחת אותו במסך.
class MeasurementHistoryPanel extends StatelessWidget {
  const MeasurementHistoryPanel({
    super.key,
    required this.entries,
    required this.onOpen,
    required this.onDelete,
    required this.onClear,
  });

  final List<MeasurementHistoryEntry> entries;
  final ValueChanged<MeasurementHistoryEntry> onOpen;
  final ValueChanged<MeasurementHistoryEntry> onDelete;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.all(AppTokens.spaceSM),
          child: Row(
            children: [
              const Expanded(child: AppSectionLabel('היסטוריה')),
              if (entries.isNotEmpty)
                AppIconButton(
                  icon: const Icon(FluentIcons.delete_24_regular),
                  size: AppIconButtonSize.medium,
                  tooltip: 'נקה את כל ההיסטוריה',
                  onPressed: onClear,
                ),
            ],
          ),
        ),
        Expanded(
          child: entries.isEmpty
              ? const OtzariaEmptyState(
                  icon: FluentIcons.history_24_regular,
                  title: 'אין עדיין היסטוריה',
                  isCompact: true,
                )
              : ScrollEdgeShadow(
                  child: ListView.builder(
                    primary: false,
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppTokens.spaceSM,
                    ),
                    itemCount: entries.length,
                    itemBuilder: (context, index) {
                      final entry = entries[index];
                      return _HistoryEntryCard(
                        key: ValueKey(entry.link.toUri()),
                        entry: entry,
                        onOpen: () => onOpen(entry),
                        onDelete: () => onDelete(entry),
                      );
                    },
                  ),
                ),
        ),
      ],
    );
  }
}

class _HistoryEntryCard extends StatelessWidget {
  const _HistoryEntryCard({
    super.key,
    required this.entry,
    required this.onOpen,
    required this.onDelete,
  });

  final MeasurementHistoryEntry entry;
  final VoidCallback onOpen;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final secondary = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    return Semantics(
      button: true,
      child: AppCard(
        margin: const EdgeInsets.only(bottom: AppTokens.spaceSM),
        padding: const EdgeInsets.all(AppTokens.spaceSM),
        onTap: onOpen,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(entry.expression, style: secondary),
            Text(entry.outcome, style: theme.textTheme.titleMedium),
            Row(
              children: [
                Expanded(
                  child: Text(
                    entry.link.opinion ?? '',
                    style: secondary,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                CopyFeedbackBuilder(
                  copyIdentity: entry.copyText,
                  onCopy: () =>
                      CopyUtils.copyPlainTextToClipboard(entry.copyText),
                  builder: (context, icon, onPressed) => AppIconButton(
                    icon: AnimatedSwapIcon(icon),
                    size: AppIconButtonSize.small,
                    tooltip: 'העתק',
                    onPressed: onPressed,
                  ),
                ),
                AppIconButton(
                  icon: const Icon(OtzariaIcons.link_24_regular),
                  size: AppIconButtonSize.small,
                  tooltip: 'העתק קישור לחישוב',
                  onPressed: () => copyLinkToClipboard(entry.link.toUri()),
                ),
                AppIconButton(
                  icon: const Icon(FluentIcons.delete_24_regular),
                  size: AppIconButtonSize.small,
                  tooltip: 'מחק מההיסטוריה',
                  onPressed: onDelete,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
