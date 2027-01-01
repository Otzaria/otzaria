import 'package:flutter/material.dart';
import 'package:otzaria/theme/app_tokens.dart';
import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:otzaria_icons/otzaria_icons.dart';
import 'package:otzaria/settings/l10n/settings_text.dart';
import 'package:otzaria/settings/l10n/settings_text_scope.dart';
import 'package:otzaria/settings/search/settings_highlighted_text.dart';
import 'package:otzaria/settings/search/settings_search_models.dart';
import 'package:otzaria/settings/view/settings_screen.dart';
import 'package:otzaria/theme/layout_tokens.dart';
import 'package:otzaria/widgets/feedback/otzaria_empty_state.dart';
import 'package:otzaria/widgets/layout/app_card.dart';
import 'package:otzaria/widgets/layout/meta_chip.dart';

/// תצוגת תוצאות חיפוש בהגדרות — מוצגת באזור התוכן כאשר השאילתה אינה ריקה.
class SettingsSearchResultsView extends StatelessWidget {
  final String query;
  final List<SettingsSearchEntry> results;
  final ValueChanged<SettingsSearchEntry> onResultTap;

  const SettingsSearchResultsView({
    super.key,
    required this.query,
    required this.results,
    required this.onResultTap,
  });

  @override
  Widget build(BuildContext context) {
    if (results.isEmpty) {
      return _buildEmptyState(context);
    }

    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(
          maxWidth: LayoutConstraints.panelContentMaxWidth,
        ),
        child: ListView.separated(
          primary: true,
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
          itemCount: results.length,
          separatorBuilder: (_, _) => const SizedBox(height: 6),
          itemBuilder: (context, index) {
            final entry = results[index];
            return SettingsSearchResultTile(
              entry: entry,
              query: query,
              onTap: () => onResultTap(entry),
            );
          },
        ),
      ),
    );
  }

  Widget _buildEmptyState(BuildContext context) {
    // גליל primary גם כשאין תוצאות: ה-Scrollbar של המסך צריך ScrollPosition.
    return CustomScrollView(
      primary: true,
      slivers: [
        SliverFillRemaining(
          hasScrollBody: false,
          child: OtzariaEmptyState(
            scrollable: false,
            icon: OtzariaIcons.search_in_settings_24_regular,
            title: context.settingsText('לא נמצאו הגדרות תואמות'),
            message: context.settingsText('נסה לחפש מילים אחרות'),
          ),
        ),
      ],
    );
  }
}

/// תוצאה אחת: אייקון הלשונית, הכותרת, התיאור ושם הלשונית.
class SettingsSearchResultTile extends StatelessWidget {
  final SettingsSearchEntry entry;
  final String query;
  final VoidCallback onTap;

  const SettingsSearchResultTile({
    super.key,
    required this.entry,
    required this.query,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return AppCard(
      onTap: onTap,
      padding: const EdgeInsets.symmetric(
        horizontal: AppTokens.spaceMD,
        vertical: AppTokens.spaceSMD,
      ),
      child: Row(
        children: [
          Icon(
            _iconForTab(entry.tab),
            size: AppTokens.iconMD,
            color: colorScheme.primary,
          ),
          const SizedBox(width: AppTokens.spaceMD),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SettingsHighlightedText(
                  text: entry.titleIn(
                    SettingsTextScope.languageOf(context),
                  ),
                  query: query,
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if (entry.subtitle.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  SettingsHighlightedText(
                    text: entry.subtitleIn(
                      SettingsTextScope.languageOf(context),
                    ),
                    query: query,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 12),
          MetaChip(
            label: context.settingsText(_tabLabel(entry.tab)),
            tone: MetaChipTone.primary,
          ),
          const SizedBox(width: 8),
          Icon(
            FluentIcons.chevron_right_24_regular,
            size: AppTokens.iconSM,
            color: colorScheme.onSurfaceVariant,
          ),
        ],
      ),
    );
  }
}

IconData _iconForTab(SettingsTab tab) {
  switch (tab) {
    case SettingsTab.design:
      return FluentIcons.paint_brush_24_regular;
    case SettingsTab.text:
      return OtzariaIcons.text_font_hebrew_24_regular;
    case SettingsTab.library:
      return OtzariaIcons.library_settings_24_regular;
    case SettingsTab.tools:
      return FluentIcons.wrench_24_regular;
    case SettingsTab.shortcuts:
      return FluentIcons.keyboard_24_regular;
    case SettingsTab.system:
      return FluentIcons.settings_24_regular;
    case SettingsTab.about:
      return OtzariaIcons.book_information_24_regular;
  }
}

String _tabLabel(SettingsTab tab) {
  switch (tab) {
    case SettingsTab.design:
      return 'מראה';
    case SettingsTab.text:
      return 'כתב';
    case SettingsTab.library:
      return 'ספרייה';
    case SettingsTab.tools:
      return 'כלים';
    case SettingsTab.shortcuts:
      return 'קיצורי מקשים';
    case SettingsTab.system:
      return 'מערכת';
    case SettingsTab.about:
      return 'אודות';
  }
}
