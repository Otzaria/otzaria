import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/material.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/settings/search/settings_search_models.dart';
import 'package:otzaria/settings/search/settings_search_results_view.dart';
import 'package:otzaria/settings/shortcuts/shortcut_list_builder.dart';
import 'package:otzaria/settings/shortcuts/shortcut_list_model.dart';
import 'package:otzaria/settings/shortcuts/shortcut_query.dart';
import 'package:otzaria/settings/shortcuts/shortcut_row_tile.dart';
import 'package:otzaria/settings/shortcuts/shortcut_search_entries.dart';
import 'package:otzaria/settings/widgets/settings_card.dart';
import 'package:otzaria/shortcuts/shortcut_assessment.dart';
import 'package:otzaria/shortcuts/view/shortcut_explanations.dart';
import 'package:otzaria/shortcuts/view/shortcut_label.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/widgets/feedback/app_info_banner.dart';
import 'package:otzaria/widgets/feedback/otzaria_empty_state.dart';
import 'package:otzaria/widgets/text/app_section_label.dart';

/// תוצאות החיפוש כשלשונית הקיצורים פתוחה: שורות הפעולות עצמן, שאפשר לשנות
/// במקום, ומתחתיהן התוצאות משאר ההגדרות.
class ShortcutSearchResults extends StatefulWidget {
  const ShortcutSearchResults({
    super.key,
    required this.query,
    required this.settingsResults,
    required this.onResultTap,
  });

  final String query;

  /// תוצאות החיפוש הכללי; אלה שכבר מוצגות כשורה מסוננות כאן.
  final List<SettingsSearchEntry> settingsResults;
  final ValueChanged<SettingsSearchEntry> onResultTap;

  @override
  State<ShortcutSearchResults> createState() => _ShortcutSearchResultsState();
}

class _ShortcutSearchResultsState extends State<ShortcutSearchResults> {
  late ShortcutQuery _query = ShortcutQuery(widget.query);

  /// מזהי השורות שכבר הוצגו לשאילתה הזו, לפי קבוצה. שורה ששונתה נשארת במקומה
  /// גם אם כבר אינה מתאימה, עד שהשאילתה משתנה.
  final Map<String, List<String>> _shown = {};

  @override
  void didUpdateWidget(ShortcutSearchResults oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.query == widget.query) return;
    _query = ShortcutQuery(widget.query);
    _shown.clear();
  }

  List<ShortcutGroup> _groupsOf(ShortcutListModel model) {
    for (final group in model.search(_query)) {
      final ids = _shown[group.id] ??= [];
      for (final row in group.rows) {
        if (!ids.contains(row.id)) ids.add(row.id);
      }
    }
    return [
      for (final MapEntry(key: id, value: rowIds) in _shown.entries)
        if ([for (final rowId in rowIds) ?model.rowById[rowId]] case final rows
            when rows.isNotEmpty)
          ShortcutGroup(id: id, title: model.group(id).title, rows: rows),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final others = [
      for (final entry in widget.settingsResults)
        if (!ShortcutSearchEntries.isRow(entry)) entry,
    ];
    return ShortcutListBuilder(
      builder: (context, model) {
        final groups = _groupsOf(model);
        final combo = groups.isEmpty ? _query.combo : null;
        if (groups.isEmpty && others.isEmpty) {
          return combo == null
              ? SettingsSearchResultsView(
                  query: widget.query,
                  results: const [],
                  onResultTap: widget.onResultTap,
                )
              : _UnusedCombo(combo: combo, model: model);
        }
        return Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              maxWidth: LayoutConstraints.panelContentMaxWidth,
            ),
            child: ListView(
              primary: true,
              padding: const EdgeInsets.fromLTRB(
                AppTokens.spaceMD,
                0,
                AppTokens.spaceMD,
                AppTokens.spaceLG,
              ),
              children: [
                if (combo != null)
                  Padding(
                    padding: const EdgeInsets.only(top: AppTokens.spaceMD),
                    child: AppInfoBanner(
                      message: _describeCombo(context, combo, model),
                    ),
                  ),
                for (final group in groups)
                  SettingsCard(
                    key: ValueKey(group.id),
                    title: group.title,
                    children: [
                      for (final row in group.rows)
                        ShortcutRowTile(
                          key: ValueKey(row.id),
                          row: row,
                          model: model,
                          query: widget.query,
                        ),
                    ],
                  ),
                if (others.isNotEmpty) ...[
                  Padding(
                    padding: const EdgeInsetsDirectional.only(
                      start: AppTokens.spaceMD,
                      end: AppTokens.spaceMD,
                      top: AppTokens.sectionGap,
                      bottom: AppTokens.titleContentGap,
                    ),
                    child: AppSectionLabel(
                      context.settingsText('בשאר ההגדרות'),
                    ),
                  ),
                  for (final entry in others) ...[
                    SettingsSearchResultTile(
                      entry: entry,
                      query: widget.query,
                      onTap: () => widget.onResultTap(entry),
                    ),
                    const SizedBox(height: AppTokens.spaceSM),
                  ],
                ],
              ],
            ),
          ),
        );
      },
    );
  }
}

ShortcutAssessment _assess(String combo, ShortcutListModel model) =>
    assessShortcut(combo, table: model.table);

String _describeCombo(
  BuildContext context,
  String combo,
  ShortcutListModel model,
) =>
    explainShortcutUse(context, _assess(combo, model)) ??
    context.settingsText(
      '{keys} פנוי',
      args: {'keys': isolatedShortcut(combo)},
    );

/// נכתב צירוף שאף פעולה אינה משתמשת בו: פנוי, או תפוס בידי משהו אחר.
class _UnusedCombo extends StatelessWidget {
  const _UnusedCombo({required this.combo, required this.model});

  final String combo;
  final ShortcutListModel model;

  @override
  Widget build(BuildContext context) {
    final isFree = _assess(combo, model).isFree;
    return CustomScrollView(
      primary: true,
      slivers: [
        SliverFillRemaining(
          hasScrollBody: false,
          child: OtzariaEmptyState(
            scrollable: false,
            icon: FluentIcons.keyboard_24_regular,
            title: isFree
                ? _describeCombo(context, combo, model)
                : isolatedShortcut(combo),
            message: isFree
                ? context.settingsText('אין פעולה שמשתמשת בצירוף הזה')
                : _describeCombo(context, combo, model),
          ),
        ),
      ],
    );
  }
}
