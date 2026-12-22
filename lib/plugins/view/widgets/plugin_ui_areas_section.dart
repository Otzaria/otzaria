import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/plugins/bloc/plugin_system_bloc.dart';
import 'package:otzaria/plugins/bloc/plugin_system_event.dart';
import 'package:otzaria/plugins/models/installed_plugin.dart';
import 'package:otzaria/plugins/models/plugin_permission_labels.dart';
import 'package:otzaria/plugins/models/plugin_ui_area.dart';
import 'package:otzaria/plugins/services/context_menu_registry.dart';
import 'package:otzaria/plugins/services/plugin_external_search_service.dart';
import 'package:otzaria/plugins/services/plugin_in_book_search_service.dart';
import 'package:otzaria/plugins/services/plugin_toolbar_registry.dart';
import 'package:otzaria/plugins/services/plugin_ui_area_access.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/settings/widgets/expandable_settings_tile.dart';
import 'package:otzaria/settings/widgets/settings_card.dart';
import 'package:otzaria/widgets/layout/expandable_card.dart';
import 'package:otzaria_icons/otzaria_icons.dart';

/// האזורים שרלוונטיים ל-[plugin]: מה שהמניפסט מאפשר, מה שהתוסף רשם בזמן ריצה,
/// ומה שהמשתמש כבר חסם (כדי שתמיד יוכל לבטל). בסדר ה-enum.
List<PluginUiArea> relevantPluginUiAreas(
  InstalledPlugin plugin, {
  PluginUiAreaAccess? access,
}) {
  final id = plugin.pluginId;
  final areas = {
    ...pluginUiAreasOf(plugin.manifest),
    ...(access ?? PluginUiAreaAccess.instance).blockedAreas(id),
    ...PluginToolbarRegistry.instance.registeredAreas(id),
    ...ContextMenuRegistry.instance.registeredAreas(id),
    if (PluginExternalSearchService.instance.isProviderPlugin(id) ||
        PluginInBookSearchService.instance.isProviderPlugin(id))
      PluginUiArea.externalSearch,
  };
  return [
    for (final area in PluginUiArea.values)
      if (areas.contains(area)) area,
  ];
}

/// "התאמה לפי אזורים": באילו אזורים באוצריא התוסף רשאי להציג רכיבים.
/// מקופל בפתיחה, ומציג רק אזורים שרלוונטיים לתוסף.
class PluginUiAreasSection extends StatefulWidget {
  const PluginUiAreasSection({
    super.key,
    required this.plugin,
    required this.isGranted,
  });

  final InstalledPlugin plugin;

  /// ההרשאות כפי שהן מוצגות כרגע במסך.
  final bool Function(String permission) isGranted;

  @override
  State<PluginUiAreasSection> createState() => _PluginUiAreasSectionState();
}

class _PluginUiAreasSectionState extends State<PluginUiAreasSection> {
  bool _isExpanded = false;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: PluginUiAreaAccess.instance,
    builder: (context, _) {
      final areas = relevantPluginUiAreas(widget.plugin);
      if (areas.isEmpty) return const SizedBox.shrink();
      final blocked = PluginUiAreaAccess.instance.blockedAreas(
        widget.plugin.pluginId,
      );
      return ExpandableCard(
        wrapInCard: false,
        isExpanded: _isExpanded,
        header: ExpandableSettingsTile(
          icon: FluentIcons.options_24_regular,
          title: context.settingsText('התאמה לפי אזורים'),
          subtitle: blocked.isEmpty
              ? context.settingsText('היכן באוצריא התוסף רשאי להוסיף רכיבים')
              : context.settingsText(
                  '{count} מתוך {total} אזורים כבויים',
                  args: {'count': blocked.length, 'total': areas.length},
                ),
          isExpanded: _isExpanded,
          onTap: () => setState(() => _isExpanded = !_isExpanded),
        ),
        children: [
          for (final area in areas)
            _buildArea(context, area, allowed: !blocked.contains(area)),
        ],
      );
    },
  );

  Widget _buildArea(
    BuildContext context,
    PluginUiArea area, {
    required bool allowed,
  }) {
    final (icon, title, description) = _describe(context, area);
    final missing = missingPermissionForUiArea(
      area,
      widget.plugin.manifest,
      widget.isGranted,
    );
    return SettingsSwitchTile(
      key: ValueKey('plugin-ui-area-${area.name}'),
      icon: icon,
      title: title,
      subtitle: missing == null
          ? description
          : context.settingsText(
              'ההרשאה "{permission}" כבויה',
              args: {
                'permission': getPermissionInfo(
                  missing,
                  manifest: widget.plugin.manifest,
                ).label,
              },
            ),
      value: allowed,
      enabled: missing == null,
      onChanged: (value) => context.read<PluginSystemBloc>().add(
        SetPluginUiAreaRequested(
          pluginId: widget.plugin.pluginId,
          area: area,
          allowed: value,
        ),
      ),
    );
  }

  static (IconData, String, String) _describe(
    BuildContext context,
    PluginUiArea area,
  ) => switch (area) {
    PluginUiArea.contextMenus => (
      FluentIcons.text_bullet_list_square_24_regular,
      context.settingsText('תפריטי לחיצה ימנית'),
      context.settingsText(
        'פריטים בתפריט שנפתח בלחיצה ימנית על טקסט, על הדגשה או על ספר',
      ),
    ),
    PluginUiArea.readerToolbars => (
      FluentIcons.app_title_24_regular,
      context.settingsText('סרגלי כלים'),
      context.settingsText('כפתורים ותפריטים בסרגל של ספרי טקסט ו־PDF'),
    ),
    PluginUiArea.overflowMenus => (
      FluentIcons.more_vertical_24_regular,
      context.settingsText('תפריטי שלוש הנקודות'),
      context.settingsText(
        'פעולות בתפריט "עוד פעולות", כולל כפתורים שעוברים אליו כשהסרגל צר',
      ),
    ),
    PluginUiArea.searchFields => (
      FluentIcons.text_field_24_regular,
      context.settingsText('כפתורים בשדות חיפוש'),
      context.settingsText(
        'בחיפוש הכללי, בחיפוש בספר, באיתור ספר ובאיתור מקור',
      ),
    ),
    PluginUiArea.searchDialog => (
      FluentIcons.checkbox_checked_24_regular,
      context.settingsText('חלון החיפוש'),
      context.settingsText(
        'תיבות סימון, מתגים וכפתורי פעולה על החיפוש, כולל הסימון שמפעיל מקור חיצוני',
      ),
    ),
    PluginUiArea.externalSearch => (
      OtzariaIcons.book_search_24_regular,
      context.settingsText('מקורות חיפוש חיצוניים'),
      context.settingsText(
        'מדורי תוצאות של התוסף והתאמות שלו בחיפוש בתוך ספר',
      ),
    ),
    PluginUiArea.libraryLookup => (
      OtzariaIcons.library_add_24_regular,
      context.settingsText('איתור ספרים ומקורות'),
      context.settingsText(
        'ספרי התוסף באיתור ספר, הסינון לפיו ומראי מקומות שלו באיתור מקור',
      ),
    ),
  };
}
