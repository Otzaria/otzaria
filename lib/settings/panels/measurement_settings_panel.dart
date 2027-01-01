import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/material.dart';
import 'package:otzaria/settings/l10n/settings_text.dart';
import 'package:otzaria/settings/search/settings_search_models.dart';
import 'package:otzaria/settings/view/settings_screen.dart';
import 'package:otzaria/settings/widgets/settings_widgets_exports.dart';
import 'package:otzaria/tools/measurement_converter/measurement_settings.dart';
import 'package:otzaria/widgets/misc/app_menu_exports.dart';

/// הגדרות מדות ושיעורים, בטאב הכלים ובחלונית ההגדרות של הכלי עצמו.
class MeasurementSettingsTab extends StatefulWidget {
  const MeasurementSettingsTab({super.key});

  /// פריטי חיפוש בהגדרות. נסרק על-ידי tool/generate_search_index.dart.
  static const List<SettingsSearchEntry> searchEntries = [
    SettingsSearchEntry(
      id: 'tools.measurements.default_category',
      title: 'קטגוריה בפתיחת הכלי',
      subtitle: 'הקטגוריה שמוצגת כשפותחים את מדות ושיעורים',
      tab: SettingsTab.tools,
      cardId: 'tools.measurements',
      keywords: [
        'מדות ושיעורים',
        'מידות ושיעורים',
        'פתיחה',
        'ברירת מחדל',
        'אורך',
        'שטח',
        'נפח',
        'משקל',
        'זמן',
      ],
    ),
    SettingsSearchEntry(
      id: 'tools.measurements.default_opinion',
      title: 'שיטת ברירת מחדל במדות ושיעורים',
      subtitle: 'להמרה בין מידות חז"ל למידות מודרניות או אמריקאיות',
      tab: SettingsTab.tools,
      cardId: 'tools.measurements.opinions',
      keywords: [
        'מדות ושיעורים',
        'מידות ושיעורים',
        'שיטה',
        'שיעורים',
        'רא"ח נאה',
        'חזון איש',
        'המרה',
      ],
    ),
  ];

  @override
  State<MeasurementSettingsTab> createState() => _MeasurementSettingsTabState();
}

class _MeasurementSettingsTabState extends State<MeasurementSettingsTab> {
  String _categoryLabel(BuildContext context, String category) =>
      switch (category) {
        'אורך' => context.settingsText('אורך'),
        'שטח' => context.settingsText('שטח'),
        'נפח' => context.settingsText('נפח'),
        'משקל' => context.settingsText('משקל'),
        'זמן' => context.settingsText('זמן'),
        _ => category,
      };

  IconData _categoryIcon(String category) => switch (category) {
    'אורך' => FluentIcons.ruler_24_regular,
    'שטח' => FluentIcons.square_24_regular,
    'נפח' => FluentIcons.cube_24_regular,
    'משקל' => FluentIcons.scales_24_regular,
    _ => FluentIcons.clock_24_regular,
  };

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SettingsCard(
          cardId: 'tools.measurements',
          title: context.settingsText('מדות ושיעורים'),
          children: [
            SettingsDropdownTile<String>(
              icon: FluentIcons.window_24_regular,
              title: context.settingsText('קטגוריה בפתיחת הכלי'),
              subtitle: context.settingsText(
                'הקטגוריה שמוצגת כשפותחים את מדות ושיעורים',
              ),
              value: MeasurementSettings.defaultCategory,
              entries: [
                for (final category in MeasurementSettings.categories)
                  AppMenuEntry(
                    value: category,
                    label: _categoryLabel(context, category),
                  ),
              ],
              onSelected: (value) {
                if (value == null) return;
                MeasurementSettings.setDefaultCategory(value);
                setState(() {});
              },
            ),
          ],
        ),
        SettingsCard(
          cardId: 'tools.measurements.opinions',
          title: context.settingsText('שיטת ברירת מחדל במדות ושיעורים'),
          subtitle: context.settingsText(
            'להמרה בין מידות חז"ל למידות מודרניות או אמריקאיות',
          ),
          children: [
            for (final category in MeasurementSettings.categories)
              SettingsDropdownTile<String>(
                icon: _categoryIcon(category),
                title: _categoryLabel(context, category),
                value: MeasurementSettings.defaultOpinion(category),
                entries: [
                  for (final opinion in MeasurementSettings.opinions[category]!)
                    AppMenuEntry(value: opinion, label: opinion),
                ],
                onSelected: (value) {
                  if (value == null) return;
                  MeasurementSettings.setDefaultOpinion(category, value);
                  setState(() {});
                },
              ),
          ],
        ),
      ],
    );
  }
}
