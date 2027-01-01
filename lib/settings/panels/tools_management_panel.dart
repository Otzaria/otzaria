import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria_icons/otzaria_icons.dart';

import 'package:otzaria/core/messages/plugin_messages.dart';
import 'package:otzaria/core/messages/settings_messages.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/plugins/bloc/plugin_system_bloc.dart';
import 'package:otzaria/plugins/bloc/plugin_system_event.dart';
import 'package:otzaria/plugins/bloc/plugin_system_state.dart';
import 'package:otzaria/plugins/bloc/plugin_updates_cubit.dart';
import 'package:otzaria/plugins/models/installed_plugin.dart';
import 'package:otzaria/plugins/models/plugin_store_trust.dart';
import 'package:otzaria/plugins/models/plugin_valid_permissions.dart';
import 'package:otzaria/plugins/services/plugin_usage_tracker.dart';
import 'package:otzaria/plugins/utils/plugin_icon_resolver.dart';
import 'package:otzaria/plugins/utils/plugin_last_used_text.dart';
import 'package:otzaria/plugins/view/plugin_actions.dart';
import 'package:otzaria/plugins/view/plugin_settings_screen.dart';
import 'package:otzaria/plugins/view/widgets/plugin_trust_dot.dart';
import 'package:otzaria/plugins/view/widgets/plugin_update_chip.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/l10n/settings_text.dart';
import 'package:otzaria/settings/engine/settings_event.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/settings/search/settings_search_models.dart';
import 'package:otzaria/settings/search/settings_search_registry.dart';
import 'package:otzaria/settings/widgets/settings_widgets_exports.dart';
import 'package:otzaria/settings/widgets/plugin_reorder_draggable.dart';
import 'package:otzaria/settings/view/settings_screen.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/tools/built_in_tools_catalog.dart';
import 'package:otzaria/utils/text/text_manipulation.dart';
import 'package:otzaria/widgets/layout/meta_chip.dart';
import 'package:otzaria/widgets/text/otzaria_search_field.dart';
import 'package:otzaria/widgets/misc/animated_pin_button.dart';
import 'package:otzaria/widgets/misc/app_menu_exports.dart';
import 'package:otzaria/widgets/misc/rtl_icon.dart';
import 'package:otzaria/widgets/widgets_exports.dart';

const String _networkAccessPermission = 'network.access';
const String _networkLocalhostPermission = 'network.localhost';

/// הרשאות הרשת שפעולת ה-bulk "גישה לרשת" מעניקה/מבטלת לפי הצהרת התוסף.
const List<String> _networkPermissions = [
  _networkAccessPermission,
  _networkLocalhostPermission,
];

/// התוספים המותקנים; ריק עד שמערכת התוספים נטענת.
List<InstalledPlugin> _installedPlugins(PluginSystemState? state) =>
    state is PluginSystemLoaded ? state.plugins : const [];

/// כרטיס "תוספים מותקנים" מוצג רק כשיש תוספים.
bool _pluginsCardShown(BuildContext context) =>
    _installedPlugins(context.read<PluginSystemBloc?>()?.state).isNotEmpty;

/// פאנל ניהול כלים (מובנים + תוספים) במסך "הגדרות › כלים".
///
/// מבנה:
/// - כלים מובנים — שורה מתקפלת; לכל שורה הסתרה/הצגה והצמדה לסרגל הניווט.
/// - תוספים מותקנים — בחירה מרובה עם סרגל פעולות (הסתרה, הצמדה, השבתה, הרשאות, מחיקה).
class ToolsManagementPanel extends StatefulWidget {
  const ToolsManagementPanel({super.key, required this.selection});

  /// מוחזק מחוץ לפאנל, כדי ש-[PluginSelectionBar] יוצג מחוץ לאזור הגלילה.
  final PluginSelection selection;

  /// פריטי חיפוש בהגדרות. נסרק על-ידי tool/generate_search_index.dart.
  static const List<SettingsSearchEntry> searchEntries = [
    SettingsSearchEntry(
      id: 'tools.management.hide',
      title: 'הסתרת כלים',
      subtitle: 'הסתר כלים מובנים או תוספים מהממשק',
      tab: SettingsTab.tools,
      cardId: 'tools.management',
      keywords: ['הסתר', 'הסתרה', 'הסתרת', 'הצג', 'מוסתר', 'כלים', 'תוספים'],
    ),
    SettingsSearchEntry(
      id: 'tools.management.pin_nav_rail',
      title: 'הצמדה לסרגל הניווט',
      subtitle: 'הצמד כלים או תוספים לסרגל הניווט הראשי',
      tab: SettingsTab.tools,
      cardId: 'tools.management',
      keywords: ['הצמד', 'הצמדה', 'ניווט', 'סרגל', 'nav rail'],
    ),
    SettingsSearchEntry(
      id: 'tools.management.plugins',
      title: 'ניהול תוספים',
      subtitle: 'השבתה, הפעלה, מחיקה והרשאות לתוספים',
      tab: SettingsTab.tools,
      cardId: 'tools.plugins',
      isShown: _pluginsCardShown,
      keywords: [
        'תוסף',
        'תוספים',
        'הרחבה',
        'הרחבות',
        'מחק',
        'מחיקה',
        'השבת',
        'השבתה',
        'הפעל',
        'הרשאות',
        'רשת',
        'אינטרנט',
        'טעינה אוטומטית',
        'בעלייה',
      ],
    ),
    SettingsSearchEntry(
      id: 'tools.management.unused_notice',
      title: 'הודעה על תוספים שאינם בשימוש',
      subtitle: 'המלצה להסיר תוספים שלא היו בשימוש במשך 30 ימי שימוש באוצריא',
      tab: SettingsTab.tools,
      cardId: 'tools.plugins',
      isShown: _pluginsCardShown,
      keywords: [
        'תוסף',
        'הרחבה',
        'הרחבות',
        'לא בשימוש',
        'הסרה',
        'התראה',
        'תזכורת',
        'המלצה',
      ],
    ),
  ];

  /// היעד של ההודעה על מה שאינו בשימוש: כרטיס התוספים, מסונן אליו בלבד.
  static const SettingsSearchEntry unusedPluginsTarget = SettingsSearchEntry(
    id: 'tools.plugins.unused',
    title: 'תוספים שאינם בשימוש',
    subtitle: '',
    tab: SettingsTab.tools,
    cardId: _pluginsCardId,
    expandSection: _unusedSection,
  );

  /// פריט חיפוש לכל כלי מובנה ולכל תוסף מותקן, כדי שחיפוש בהגדרות ימצא אותם בשמם.
  static List<SettingsSearchEntry> toolSearchEntries(
    List<InstalledPlugin> plugins,
  ) {
    final installedIds = plugins.map((plugin) => plugin.pluginId).toSet();
    _pluginEntries.removeWhere((id, entry) => !installedIds.contains(id));
    return [
      ..._builtInToolEntries,
      for (final plugin in plugins) _pluginSearchEntry(plugin),
    ];
  }

  // מטמון טקסטי החיפוש ממופתח לפי הפריט עצמו, ולכן פריט נבנה מחדש רק כשהתוסף השתנה.
  static final Map<String, SettingsSearchEntry> _pluginEntries = {};

  static SettingsSearchEntry _pluginSearchEntry(InstalledPlugin plugin) {
    final description = plugin.manifest.description;
    final cached = _pluginEntries[plugin.pluginId];
    if (cached != null &&
        cached.title == plugin.name &&
        cached.keywords.first == description) {
      return cached;
    }
    return _pluginEntries[plugin.pluginId] = SettingsSearchEntry(
      id: 'tools.plugin.${plugin.pluginId}',
      title: plugin.name,
      subtitle: _pluginEntrySubtitle,
      tab: SettingsTab.tools,
      cardId: _pluginsCardId,
      expandSection: '$_pluginSectionPrefix${plugin.pluginId}',
      keywords: [description, plugin.pluginId],
    );
  }

  static final List<SettingsSearchEntry> _builtInToolEntries = [
    for (final meta in kBuiltInToolsCatalog)
      SettingsSearchEntry(
        id: 'tools.builtin.${meta.toolId}',
        title: meta.label,
        subtitle: _builtInEntrySubtitle,
        tab: SettingsTab.tools,
        cardId: _builtInCardId,
        expandSection: '$_builtInSectionPrefix${meta.toolId}',
      ),
  ];

  @override
  State<ToolsManagementPanel> createState() => _ToolsManagementPanelState();
}

const String _builtInEntrySubtitle = 'כלי מובנה';
const String _pluginEntrySubtitle = 'תוסף מותקן';
const String _builtInSectionPrefix = 'builtin:';
const String _pluginSectionPrefix = 'plugin:';
const String _unusedSection = 'unused';

/// מזהי העוגנים של שני האזורים — משמשים גם לחיפוש (SettingsAnchor + searchEntries)
/// וגם להרחבה אוטומטית בניווט מחיפוש.
const String _builtInCardId = 'tools.management';
const String _pluginsCardId = 'tools.plugins';

class _ToolsManagementPanelState extends State<ToolsManagementPanel> {
  Set<String> get _selectedIds => widget.selection.ids;
  bool get _isSelectionMode => widget.selection.active;

  /// מפתחות גלובליים לעטיפות האנימציה — מאפשרים לקרוא ל-playAnimation ישירות.
  final Map<String, GlobalKey<_AnimatedPluginMoveWrapperState>>
  _moveWrapperKeys = {};

  bool _updateCheckRequested = false;

  final TextEditingController _search = TextEditingController();
  String _query = '';

  /// מציג רק תוספים שלא היו בשימוש לאורך זמן.
  bool _unusedOnly = false;
  Set<String> _unused = const {};
  late final StreamSubscription<void> _usageChanges;

  /// מצב פתיחה/סגירה של אזור הכלים המובנים — סגור כברירת מחדל.
  bool _builtInExpanded = false;

  // הרחבה אוטומטית בניווט מחיפוש לכלים המובנים.
  late final ValueListenable<bool> _builtInFlash;

  @override
  void initState() {
    super.initState();
    final registry = SettingsSearchRegistry.instance;
    _builtInFlash = registry.flashNotifierFor(_builtInCardId);
    _builtInFlash.addListener(_onBuiltInFlash);
    registry.registerSectionOpener(_builtInCardId, _openSearchResult);
    registry.registerSectionOpener(_pluginsCardId, _openSearchResult);
    widget.selection.addListener(_onSelectionChanged);
    _usageChanges = PluginUsageTracker.instance.changes.listen((_) {
      if (mounted) setState(_deselectUsedAgain);
    });
  }

  /// תוצאת חיפוש של כלי מובנה פותחת את רשימת הכלים; של תוסף מסננת אליו.
  void _openSearchResult(String section, {bool Function()? isCurrent}) {
    if (!mounted) return;
    if (section.startsWith(_builtInSectionPrefix)) {
      setState(() => _builtInExpanded = true);
      return;
    }
    if (section == _unusedSection) {
      _search.clear();
      setState(() {
        _query = '';
        _unusedOnly = true;
      });
      return;
    }
    if (!section.startsWith(_pluginSectionPrefix)) return;
    final pluginId = section.substring(_pluginSectionPrefix.length);
    final pluginState = context.read<PluginSystemBloc>().state;
    final plugin = pluginState is PluginSystemLoaded
        ? pluginState.plugins.where((p) => p.pluginId == pluginId).firstOrNull
        : null;
    final query = plugin?.name ?? pluginId;
    _search.text = query;
    setState(() {
      _query = query;
      _unusedOnly = false;
    });
  }

  void _onSelectionChanged() => setState(() {});

  /// מי ששימש שוב, גם בחלון אחר, נעלם מהסינון ולכן גם מהסימון להסרה.
  void _deselectUsedAgain() {
    final before = _unused;
    _unused = _unusedIn(
      _installedPlugins(context.read<PluginSystemBloc>().state),
    );
    final used = before.difference(_unused).intersection(_selectedIds);
    if (_unusedOnly && used.isNotEmpty) {
      widget.selection.retain(_selectedIds.difference(used));
    }
  }

  static Set<String> _unusedIn(List<InstalledPlugin> plugins) => {
    for (final plugin in plugins)
      if (PluginUsageTracker.instance.isUnused(plugin)) plugin.pluginId,
  };

  /// "הסרה מרוכזת": כל המוצגים שאינם בשימוש נכנסים לבחירה המרובה, ושם אפשר
  /// לשנות את הסימון לפני המחיקה.
  void _selectUnused(List<InstalledPlugin> plugins, Set<String> unused) {
    setState(() => _unusedOnly = true);
    widget.selection
      ..enter(onlyIfUnused: true)
      ..selectAll([
        for (final plugin in _visiblePlugins(plugins, unused)) plugin.pluginId,
      ]);
  }

  /// לתוסף ללא ממשק אין כרטיסייה שבה בודקים עדכונים, ולכן בודקים כאן.
  void _requestHeadlessUpdateCheck(List<InstalledPlugin> plugins) {
    if (_updateCheckRequested || plugins.every((p) => p.hasToolPage)) return;
    _updateCheckRequested = true;
    final cubit = context.read<PluginUpdatesCubit>();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) cubit.ensureChecked(plugins);
    });
  }

  @override
  void dispose() {
    _builtInFlash.removeListener(_onBuiltInFlash);
    final registry = SettingsSearchRegistry.instance;
    registry.unregisterSectionOpener(_builtInCardId, _openSearchResult);
    registry.unregisterSectionOpener(_pluginsCardId, _openSearchResult);
    widget.selection.removeListener(_onSelectionChanged);
    unawaited(_usageChanges.cancel());
    _search.dispose();
    super.dispose();
  }

  /// בלי ניקוד ובלי הבדל אותיות גדולות, כמו בשאר שדות הסינון.
  static String _normalize(String text) =>
      removeVolwels(text).toLowerCase().trim();

  /// התוספים שמתאימים לחיפוש: לפי שם, תיאור או מזהה. משנה רק את התצוגה.
  List<InstalledPlugin> _visiblePlugins(
    List<InstalledPlugin> all,
    Set<String> unused,
  ) {
    final plugins = _unusedOnly
        ? all.where((p) => unused.contains(p.pluginId)).toList()
        : all;
    final query = _normalize(_query);
    if (query.isEmpty) return plugins;
    return plugins
        .where(
          (p) => [
            p.name,
            p.manifest.description,
            p.pluginId,
          ].any((text) => _normalize(text).contains(query)),
        )
        .toList();
  }

  void _onBuiltInFlash() {
    if (_builtInFlash.value && !_builtInExpanded && mounted) {
      setState(() => _builtInExpanded = true);
    }
  }

  void _toggleSelection(String id, bool? value) => widget.selection.toggle(
    id,
    selected: value == true,
    inUse: !_unused.contains(id),
  );

  // ── פעולות כלי מובנה (לחצן בשורה) ───────────────────────────────────────────

  void _toggleBuiltInHide(String toolId, SettingsState state) {
    final next = Set<String>.from(state.hiddenBuiltInToolIds);
    if (!next.add(toolId)) next.remove(toolId);
    context.read<SettingsBloc>().add(UpdateHiddenBuiltInToolIds(next));
  }

  void _toggleBuiltInPin(String toolId, SettingsState state) {
    final next = Set<String>.from(state.builtInToolsPinnedToNavRail);
    if (!next.add(toolId)) next.remove(toolId);
    context.read<SettingsBloc>().add(UpdateBuiltInToolsPinnedToNavRail(next));
  }

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<PluginSystemBloc, PluginSystemState>(
      builder: (context, pluginState) {
        return BlocBuilder<SettingsBloc, SettingsState>(
          buildWhen: SettingsState.changedBesidesPaneLayout,
          builder: (context, settingsState) {
            final plugins = _installedPlugins(pluginState);
            _pruneStaleSelection(plugins);
            final unused = _unused = _unusedIn(plugins);
            _requestHeadlessUpdateCheck(plugins);
            final visiblePlugins = _visiblePlugins(plugins, unused);
            _syncShownPlugins(plugins, visiblePlugins);
            return LayoutBuilder(
              builder: (context, constraints) {
                final rowMaxWidth = constraints.maxWidth;
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SettingsCard(
                      cardId: _builtInCardId,
                      title: context.settingsText('כלים מובנים'),
                      children: [
                        ExpandableCard(
                          wrapInCard: false,
                          isExpanded: _builtInExpanded,
                          header: ExpandableSettingsTile(
                            icon: FluentIcons.apps_24_regular,
                            title: context.settingsText('רשימת הכלים'),
                            subtitle: context.settingsText(
                              'הסתר כלים מהממשק או הצמד אותם לסרגל הניווט הראשי.',
                            ),
                            isExpanded: _builtInExpanded,
                            onTap: () => setState(
                              () => _builtInExpanded = !_builtInExpanded,
                            ),
                          ),
                          children: _builtInToolRows(settingsState),
                        ),
                      ],
                    ),
                    if (pluginState case PluginSystemError(
                      message: PluginMessages.pluginDatabaseUnreadable,
                    ))
                      SettingsCard(
                        cardId: _pluginsCardId,
                        title: context.settingsText('תוספים מותקנים'),
                        children: [
                          OtzariaEmptyState(
                            isCompact: true,
                            icon: FluentIcons.warning_24_regular,
                            title: PluginMessages.pluginDatabaseUnreadable,
                            action: ActionButton.neutral(
                              text: PluginMessages.retry,
                              icon: FluentIcons.arrow_sync_24_regular,
                              onPressed: () => context
                                  .read<PluginSystemBloc>()
                                  .add(LoadPlugins()),
                            ),
                          ),
                        ],
                      ),
                    if (plugins.isNotEmpty) ...[
                      SettingsCard(
                        cardId: _pluginsCardId,
                        title: context.settingsText('תוספים מותקנים'),
                        children: [
                          // כותרת + סרגל פעולות כילד אחד כדי ש-divider יופיע רק בין הכותרת לשורות.
                          Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              SettingsActionTile.text(
                                icon: FluentIcons.puzzle_piece_24_regular,
                                title: context.settingsText('רשימת התוספים'),
                                subtitle: context.settingsText(
                                  'נהל את התוספים שלך: השבתה, הסתרה, הצמדה, הרשאות ומחיקה. גרור לשינוי סדר.',
                                ),
                                // LayoutBuilder + Tooltip(OverlayPortal) reactivation
                                // during drag reorder crashes here.
                                responsiveActions: false,
                                actions: _isSelectionMode
                                    ? const []
                                    : [
                                        ActionButton.neutral(
                                          icon: FluentIcons
                                              .multiselect_rtl_24_regular,
                                          text: context.settingsText('בחירה'),
                                          onPressed: () =>
                                              widget.selection.enter(
                                                onlyIfUnused: _unusedOnly,
                                              ),
                                        ),
                                      ],
                              ),
                              Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: AppTokens.spaceMD,
                                  vertical: AppTokens.spaceSM,
                                ),
                                child: OtzariaSearchField(
                                  controller: _search,
                                  hintText: context.settingsText('חיפוש תוסף'),
                                  onChanged: (value) =>
                                      setState(() => _query = value),
                                  onClear: () => setState(() => _query = ''),
                                ),
                              ),
                              if (unused.isNotEmpty || _unusedOnly)
                                Align(
                                  alignment: AlignmentDirectional.centerStart,
                                  child: Padding(
                                    padding: const EdgeInsetsDirectional.only(
                                      start: AppTokens.spaceMD,
                                      end: AppTokens.spaceMD,
                                      bottom: AppTokens.spaceSM,
                                    ),
                                    child: Wrap(
                                      spacing: AppTokens.spaceSM,
                                      runSpacing: AppTokens.spaceXS,
                                      crossAxisAlignment:
                                          WrapCrossAlignment.center,
                                      children: [
                                        FilterChip(
                                          label: Text(
                                            context.settingsText(
                                              'לא בשימוש ({count})',
                                              args: {'count': unused.length},
                                            ),
                                          ),
                                          tooltip: context.settingsText(
                                            'הצג רק תוספים שלא היו בשימוש במשך 30 ימי שימוש באוצריא',
                                          ),
                                          selected: _unusedOnly,
                                          onSelected: (value) => setState(
                                            () => _unusedOnly = value,
                                          ),
                                        ),
                                        if (!_isSelectionMode &&
                                            visiblePlugins.any(
                                              (p) =>
                                                  unused.contains(p.pluginId),
                                            ))
                                          ActionButton.warningSoft(
                                            icon: FluentIcons.delete_24_regular,
                                            text: context.settingsText(
                                              'הסרה מרוכזת',
                                            ),
                                            tooltip: context.settingsText(
                                              'מסמן את כל מה שאינו בשימוש. אפשר להוריד סימונים לפני המחיקה.',
                                            ),
                                            onPressed: () => _selectUnused(
                                              plugins,
                                              unused,
                                            ),
                                          ),
                                      ],
                                    ),
                                  ),
                                ),
                            ],
                          ),
                          if (visiblePlugins.isEmpty)
                            OtzariaEmptyState(
                              isCompact: true,
                              icon: OtzariaIcons.search_24_regular,
                              title: context.settingsText(
                                unused.isEmpty && _unusedOnly
                                    ? 'אין תוספים שאינם בשימוש'
                                    : 'לא נמצאו תוספים',
                              ),
                            ),
                          ..._pluginRows(
                            visiblePlugins,
                            plugins,
                            unused,
                            rowMaxWidth,
                          ),
                          SettingsSwitchTile(
                            icon: FluentIcons.alert_24_regular,
                            title: context.settingsText(
                              'הודעה על תוספים שאינם בשימוש',
                            ),
                            subtitle: context.settingsText(
                              'המלצה להסיר תוספים שלא היו בשימוש במשך 30 ימי שימוש באוצריא',
                            ),
                            value: settingsState.unusedPluginsNotice,
                            onChanged: (value) => context
                                .read<SettingsBloc>()
                                .add(UpdateUnusedPluginsNotice(value)),
                          ),
                        ],
                      ),
                    ],
                  ],
                );
              },
            );
          },
        );
      },
    );
  }

  List<Widget> _builtInToolRows(SettingsState state) {
    return [
      // אותו סדר שהמשתמש רואה במשגר הכלים, כולל סדר שהוא קבע בעצמו.
      for (final meta in orderedBuiltInTools(state.builtInToolsOrder))
        _BuiltInToolRow(
          meta: meta,
          hidden: state.hiddenBuiltInToolIds.contains(meta.toolId),
          pinnedToNavRail: state.builtInToolsPinnedToNavRail.contains(
            meta.toolId,
          ),
          onToggleHide: () => _toggleBuiltInHide(meta.toolId, state),
          onTogglePin: () => _toggleBuiltInPin(meta.toolId, state),
        ),
    ];
  }

  /// [plugins] הם התוספים המוצגים (אחרי סינון) ו-[all] הרשימה המלאה: הזזה
  /// וגרירה פועלות על [all], כדי שהסדר השמור לא יושפע מהסינון.
  List<Widget> _pluginRows(
    List<InstalledPlugin> plugins,
    List<InstalledPlugin> all,
    Set<String> unused,
    double rowMaxWidth,
  ) {
    return [
      for (int i = 0; i < plugins.length; i++)
        _AnimatedPluginMoveWrapper(
          key: _moveWrapperKeys.putIfAbsent(
            plugins[i].pluginId,
            () => GlobalKey(),
          ),
          child: _DraggableSettingsPluginRow(
            onAcceptSource: (sourceId) => _handleReorder(
              context: context,
              allPlugins: all,
              sourcePluginId: sourceId,
              targetPluginId: plugins[i].pluginId,
            ),
            row: _PluginRow(
              plugin: plugins[i],
              unused: unused.contains(plugins[i].pluginId),
              rowMaxWidth: rowMaxWidth,
              isSelectionMode: _isSelectionMode,
              selected: _selectedIds.contains(plugins[i].pluginId),
              onSelectChanged: (v) => _toggleSelection(plugins[i].pluginId, v),
              isFirst: i == 0,
              isLast: i == plugins.length - 1,
              onMoveUp: i == 0
                  ? null
                  : () => _handleMove(
                      all,
                      all.indexOf(plugins[i]),
                      all.indexOf(plugins[i - 1]),
                    ),
              onMoveDown: i == plugins.length - 1
                  ? null
                  : () => _handleMove(
                      all,
                      all.indexOf(plugins[i]),
                      all.indexOf(plugins[i + 1]),
                    ),
              onToggleHide: () => togglePluginShowInTools(context, plugins[i]),
              onTogglePinNavRail: () =>
                  togglePluginPinnedToNavRail(context, plugins[i]),
              onToggleEnabled: () => togglePluginEnabled(context, plugins[i]),
              onToggleNetworkAccess: () =>
                  togglePluginNetworkAccess(context, plugins[i]),
              onToggleRunOnStartup: () =>
                  togglePluginRunOnStartup(context, plugins[i]),
              onResetData: () => showResetPluginDataDialog(context, plugins[i]),
              onDelete: () => showDeletePluginDialog(context, plugins[i]),
            ),
          ),
        ),
    ];
  }

  void _handleMove(List<InstalledPlugin> plugins, int from, int to) {
    final movedId = plugins[from].pluginId;
    final movedUp = to < from;
    final reordered = List.of(plugins);
    final item = reordered.removeAt(from);
    reordered.insert(to, item);
    final ids = reordered.map((p) => p.pluginId).toList();
    // Reordering during LayoutBuilder's buildScope can crash OverlayPortal reactivation.
    // Dispatch in the next frame's normal build phase.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      context.read<PluginSystemBloc>().add(ReorderPluginsRequested(ids));
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _moveWrapperKeys[movedId]?.currentState?.playAnimation(
          movedUp: movedUp,
        );
      });
    });
  }

  void _handleReorder({
    required BuildContext context,
    required List<InstalledPlugin> allPlugins,
    required String sourcePluginId,
    required String targetPluginId,
  }) {
    final ids = reorderedPluginIds(allPlugins, sourcePluginId, targetPluginId);
    // Same deferral as _handleMove: prevents LayoutBuilder + BlocBuilder
    // dirty collision that causes OverlayPortal reactivation crash.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      this.context.read<PluginSystemBloc>().add(ReorderPluginsRequested(ids));
    });
  }

  /// מנקה מזהי תוספים נבחרים שאינם רלוונטיים עוד (תוסף שהוסר). חייב לקרות
  /// בתוך build כי הנתונים מגיעים מ-BlocBuilder.
  void _pruneStaleSelection(List<InstalledPlugin> plugins) {
    if (_selectedIds.isEmpty) return;
    // plugins ריק = מצב טעינה; אל נקה את הבחירה בינתיים, כי ה-IDs עדיין תקינים.
    if (plugins.isEmpty) return;
    final validIds = <String>{for (final p in plugins) p.pluginId};
    if (_selectedIds.difference(validIds).isNotEmpty) {
      // עדכון המצב אסור ב-build; מזיזים אותו לאחר ה-frame.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        widget.selection.retain(validIds);
      });
    }
  }

  /// מעדכן את הסרגל אילו תוספים מוצגים, כדי ש"בחר את המוצגים" יפעל עליהם.
  void _syncShownPlugins(
    List<InstalledPlugin> all,
    List<InstalledPlugin> visible,
  ) {
    final shown = visible.length == all.length
        ? null
        : {for (final p in visible) p.pluginId};
    if (setEquals(shown, widget.selection.shown)) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.selection.shown = shown;
    });
  }
}

// ──────────────────────────────────────────────────────────────────────────────
// סרגל הפעולות (תוספים בלבד)
// ──────────────────────────────────────────────────────────────────────────────

/// מצב הבחירה המרובה של התוספים. מוחזק מחוץ לאזור הגלילה, כדי שהסרגל
/// והפאנל ישתפו אותו.
class PluginSelection extends ChangeNotifier {
  Set<String>? _ids;
  Set<String>? _shown;
  bool _onlyIfUnused = false;
  final Set<String> _chosenInUse = {};

  /// האם הבחירה התחילה מרשימת התוספים שאינם בשימוש.
  bool get onlyIfUnused => _onlyIfUnused;

  Set<String> get chosenInUse => Set.unmodifiable(_chosenInUse);

  /// האם מצב הבחירה פעיל.
  bool get active => _ids != null;

  /// התוספים שנבחרו.
  Set<String> get ids => _ids ?? const {};

  /// התוספים שמוצגים כשיש סינון; null = כולם.
  Set<String>? get shown => _shown;

  set shown(Set<String>? value) {
    _shown = value;
    notifyListeners();
  }

  void enter({bool onlyIfUnused = false}) {
    _onlyIfUnused = onlyIfUnused;
    _chosenInUse.clear();
    _ids = <String>{};
    notifyListeners();
  }

  void exit() {
    _onlyIfUnused = false;
    _chosenInUse.clear();
    _ids = null;
    notifyListeners();
  }

  /// [inUse]: התוסף בשימוש ברגע הבחירה.
  void toggle(String id, {required bool selected, bool inUse = false}) {
    final next = {...ids};
    if (selected) {
      next.add(id);
    } else {
      next.remove(id);
    }
    if (selected && inUse) {
      _chosenInUse.add(id);
    } else {
      _chosenInUse.remove(id);
    }
    _ids = next;
    notifyListeners();
  }

  void selectAll(
    Iterable<String> toSelect, {
    bool Function(String id)? inUse,
  }) {
    if (inUse != null) {
      _chosenInUse.addAll(
        toSelect.where((id) => !ids.contains(id) && inUse(id)),
      );
    }
    _ids = {...ids, ...toSelect};
    notifyListeners();
  }

  void retain(Set<String> valid) {
    _ids = ids.intersection(valid);
    _chosenInUse.retainAll(valid);
    notifyListeners();
  }
}

/// סרגל הבחירה: ספירה, ביטול, "בחר הכל" ופעולות הבחירה. מוצג מעל אזור
/// הגלילה ולא בתוך הכרטיס, כדי שיישאר נגיש גם כשהרשימה ארוכה.
class PluginSelectionBar extends StatelessWidget {
  const PluginSelectionBar({super.key, required this.selection});

  final PluginSelection selection;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: selection,
      builder: (context, _) {
        final plugins = switch (context.watch<PluginSystemBloc>().state) {
          PluginSystemLoaded(:final plugins) => plugins,
          _ => const <InstalledPlugin>[],
        };
        return AnimatedSize(
          duration: AppMotion.duration(context, AppTokens.animNormal),
          curve: Curves.easeInOut,
          child: !selection.active || plugins.isEmpty
              ? const SizedBox(width: double.infinity)
              : Align(
                  alignment: Alignment.topCenter,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(
                      maxWidth: LayoutConstraints.panelContentMaxWidth,
                    ),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(
                        AppTokens.spaceMD,
                        AppTokens.spaceSM,
                        AppTokens.spaceMD,
                        AppTokens.spaceSM,
                      ),
                      child: AppCard(
                        // הסרגל מחוץ לאזור הגלילה: בחלון נמוך או בהגדלת טקסט
                        // שורות הכפתורים היו תופסות את כל החלון ומשאירות את הרשימה
                        // בלי מקום. מגבילים אותו וגוללים בתוכו.
                        child: ConstrainedBox(
                          constraints: BoxConstraints(
                            maxHeight: MediaQuery.sizeOf(context).height * 0.45,
                          ),
                          child: SingleChildScrollView(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                _SelectionHeader(
                                  selection: selection,
                                  plugins: plugins,
                                ),
                                _ActionBar(
                                  selection: selection,
                                  plugins: plugins,
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
        );
      },
    );
  }
}

class _SelectionHeader extends StatelessWidget {
  const _SelectionHeader({required this.selection, required this.plugins});

  final PluginSelection selection;
  final List<InstalledPlugin> plugins;

  @override
  Widget build(BuildContext context) {
    final shown = selection.shown ?? {for (final p in plugins) p.pluginId};
    return Padding(
      padding: const EdgeInsetsDirectional.only(
        start: AppTokens.spaceSM,
        end: AppTokens.spaceMD,
        top: AppTokens.spaceXS,
      ),
      child: Row(
        children: [
          AppIconButton(
            icon: const Icon(FluentIcons.dismiss_24_regular),
            tooltip: context.settingsText('ביטול'),
            onPressed: selection.exit,
          ),
          Expanded(
            child: Text(
              context.settingsText(
                '{count} נבחרו',
                args: {'count': selection.ids.length},
              ),
              style: Theme.of(context).textTheme.titleSmall,
            ),
          ),
          ActionButton.ghost(
            icon: FluentIcons.checkbox_checked_24_regular,
            text: context.settingsText(
              selection.shown == null ? 'בחר הכל' : 'בחר את המוצגים',
            ),
            onPressed: shown.every(selection.ids.contains)
                ? null
                : () => selection.selectAll(
                    shown,
                    inUse: (id) => !plugins.any(
                      (p) =>
                          p.pluginId == id &&
                          PluginUsageTracker.instance.isUnused(p),
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}

class _ActionBar extends StatelessWidget {
  final PluginSelection selection;
  final List<InstalledPlugin> plugins;

  const _ActionBar({
    required this.selection,
    required this.plugins,
  });

  Iterable<InstalledPlugin> get _selectedPlugins =>
      plugins.where((p) => selection.ids.contains(p.pluginId));

  /// הנבחרים שיש להם דף — רק עליהם חלות הסתרה והצמדה לניווט.
  Iterable<InstalledPlugin> get _selectedPagePlugins =>
      _selectedPlugins.where((p) => p.hasToolPage);

  /// האם כל התוספים שנבחרו כבר מוסתרים מחלונית ההרחבות?
  bool get _allSelectedHiddenFromTools {
    final selected = _selectedPagePlugins;
    return selected.isNotEmpty && selected.every((p) => !p.showInTools);
  }

  /// האם כל התוספים שנבחרו כבר מוצמדים ל-nav rail?
  bool get _allSelectedArePinnedToNav {
    final selected = _selectedPagePlugins;
    return selected.isNotEmpty && selected.every((p) => p.pinnedToNavRail);
  }

  bool get _allSelectedPluginsEnabled =>
      _selectedPlugins.every((p) => p.enabled);

  bool get _allSelectedHaveNetworkAccess {
    final eligible = _selectedPlugins
        .where((p) => p.manifest.permissions.contains(_networkAccessPermission))
        .toList();
    return eligible.isNotEmpty && eligible.every((p) => p.networkAccessGranted);
  }

  bool get _anySelectedHasNetworkPermission => _selectedPlugins.any(
    (p) => p.manifest.permissions.contains(_networkAccessPermission),
  );

  bool get _allSelectedHaveStartupEnabled {
    final eligible = _selectedPlugins
        .where(
          (p) => p.manifest.permissions.contains(pluginRunOnStartupPermission),
        )
        .toList();
    return eligible.isNotEmpty && eligible.every((p) => p.runOnStartupGranted);
  }

  bool get _anySelectedHasStartupPermission => _selectedPlugins.any(
    (p) => p.manifest.permissions.contains(pluginRunOnStartupPermission),
  );

  @override
  Widget build(BuildContext context) {
    final hasSelection = selection.ids.isNotEmpty;

    return SizedBox(
      width: double.infinity,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
        child: Wrap(
          spacing: 8,
          runSpacing: 0,
          children: [
            ActionButton.neutral(
              icon: _allSelectedHiddenFromTools
                  ? FluentIcons.eye_24_regular
                  : FluentIcons.eye_off_24_regular,
              text: context.settingsText(
                _allSelectedHiddenFromTools ? 'הצג' : 'הסתר',
              ),
              onPressed: _selectedPagePlugins.isNotEmpty
                  ? () => _onToggleShowInTools(context)
                  : null,
            ),
            ActionButton.neutral(
              icon: _allSelectedArePinnedToNav
                  ? FluentIcons.pin_24_filled
                  : FluentIcons.pin_24_regular,
              text: context.settingsText(
                _allSelectedArePinnedToNav ? 'הסר מניווט' : 'הצמד לניווט',
              ),
              onPressed: _selectedPagePlugins.isNotEmpty
                  ? () => _onTogglePinNavRail(context)
                  : null,
            ),
            ActionButton.neutral(
              icon: _allSelectedPluginsEnabled
                  ? FluentIcons.pause_circle_24_regular
                  : FluentIcons.play_circle_24_regular,
              text: context.settingsText(
                _allSelectedPluginsEnabled ? 'השבת' : 'הפעל',
              ),
              onPressed: hasSelection ? () => _onToggleEnabled(context) : null,
            ),
            ActionButton.neutral(
              icon: _allSelectedHaveNetworkAccess
                  ? FluentIcons.globe_prohibited_24_regular
                  : FluentIcons.globe_24_regular,
              text: context.settingsText(
                _allSelectedHaveNetworkAccess ? 'דחיה מהרשת' : 'גישה לרשת',
              ),
              onPressed: hasSelection && _anySelectedHasNetworkPermission
                  ? () => _setNetworkAccess(
                      context,
                      granted: !_allSelectedHaveNetworkAccess,
                    )
                  : null,
            ),
            ActionButton.neutral(
              icon: _allSelectedHaveStartupEnabled
                  ? FluentIcons.power_24_filled
                  : FluentIcons.power_24_regular,
              text: context.settingsText(
                _allSelectedHaveStartupEnabled
                    ? 'ביטול הפעלה ברקע'
                    : 'אישור הפעלה ברקע',
              ),
              onPressed: hasSelection && _anySelectedHasStartupPermission
                  ? () => _setRunOnStartup(
                      context,
                      granted: !_allSelectedHaveStartupEnabled,
                    )
                  : null,
            ),
            ActionButton.ghost(
              icon: FluentIcons.delete_24_regular,
              text: context.settingsText('מחק'),
              onPressed: hasSelection ? () => _onDelete(context) : null,
            ),
          ],
        ),
      ),
    );
  }

  // ── Actions ─────────────────────────────────────────────────────────────────

  void _onToggleShowInTools(BuildContext context) {
    final shouldShow = _allSelectedHiddenFromTools;
    final bloc = context.read<PluginSystemBloc>();
    for (final p in _selectedPagePlugins) {
      bloc.add(
        SetPluginShowInToolsRequested(
          pluginId: p.pluginId,
          showInTools: shouldShow,
        ),
      );
    }
    UiSnack.show(
      shouldShow
          ? SettingsMessages.pluginsShownInTools
          : SettingsMessages.pluginsHiddenFromTools,
    );
  }

  void _onTogglePinNavRail(BuildContext context) {
    final shouldPin = !_allSelectedArePinnedToNav;
    final bloc = context.read<PluginSystemBloc>();
    for (final p in _selectedPagePlugins) {
      if (shouldPin) {
        bloc.add(PinPluginToNavRailRequested(p.pluginId));
      } else {
        bloc.add(UnpinPluginFromNavRailRequested(p.pluginId));
      }
    }
  }

  void _onToggleEnabled(BuildContext context) {
    final ids = [for (final p in _selectedPlugins) p.pluginId];
    if (_allSelectedPluginsEnabled) {
      disablePluginsAfterWarning(context, ids);
      return;
    }
    final bloc = context.read<PluginSystemBloc>();
    for (final pluginId in ids) {
      bloc.add(EnablePluginRequested(pluginId));
    }
  }

  void _setNetworkAccess(BuildContext context, {required bool granted}) {
    final bloc = context.read<PluginSystemBloc>();
    var updated = false;
    for (final p in _selectedPlugins) {
      for (final permission in _networkPermissions) {
        if (!p.manifest.permissions.contains(permission)) continue;
        bloc.add(
          SetPluginPermissionRequested(
            pluginId: p.pluginId,
            permission: permission,
            granted: granted,
          ),
        );
        updated = true;
      }
    }
    if (!updated) {
      UiSnack.showError(SettingsMessages.noSelectedPluginUsesNetwork);
      return;
    }
    UiSnack.show(
      granted
          ? SettingsMessages.networkAccessGranted
          : SettingsMessages.networkAccessRevoked,
    );
  }

  void _setRunOnStartup(BuildContext context, {required bool granted}) {
    final eligible = _selectedPlugins
        .where(
          (p) => p.manifest.permissions.contains(pluginRunOnStartupPermission),
        )
        .toList();
    if (eligible.isEmpty) {
      UiSnack.showError(SettingsMessages.noSelectedPluginSupportsStartup);
      return;
    }
    final bloc = context.read<PluginSystemBloc>();
    for (final p in eligible) {
      bloc.add(
        SetPluginPermissionRequested(
          pluginId: p.pluginId,
          permission: pluginRunOnStartupPermission,
          granted: granted,
        ),
      );
    }
    UiSnack.show(
      granted
          ? SettingsMessages.runOnStartupEnabled
          : SettingsMessages.runOnStartupDisabled,
    );
  }

  Future<void> _onDelete(BuildContext context) async {
    final plugins = _selectedPlugins.toList();
    if (await showDeletePluginsDialog(
      context,
      plugins,
      onlyIfUnused: selection.onlyIfUnused,
      chosenInUse: selection.chosenInUse,
    )) {
      selection.exit();
    }
  }
}

// ──────────────────────────────────────────────────────────────────────────────
// שורות הטבלה
// ──────────────────────────────────────────────────────────────────────────────

/// כפתור אייקון דו-מצבי — כשהמצב *כבוי* (לא נבחר) מקבל רקע [offBackgroundColor]
/// (ברירת מחדל cs.surfaceContainerHighest), כדי להבליט שהאפשרות מושבתת (למשל:
/// מוסתר, ללא גישה לרשת). ל"טעינה בעלייה" כבויה מועבר cs.errorContainer.
Widget _toggleIconButton(
  BuildContext context, {
  required String tooltip,
  required bool isSelected,
  required IconData icon,
  required IconData selectedIcon,
  required VoidCallback onPressed,
  Color? offBackgroundColor,
  Color? offForegroundColor,
}) {
  final cs = Theme.of(context).colorScheme;
  return AppIconButton(
    tooltip: tooltip,
    isSelected: isSelected,
    icon: Icon(icon),
    selectedIcon: Icon(selectedIcon),
    backgroundColor: isSelected
        ? null
        : (offBackgroundColor ?? cs.surfaceContainerHighest),
    foregroundColor: isSelected
        ? null
        : (offForegroundColor ?? cs.onSurfaceVariant),
    onPressed: onPressed,
  );
}

/// שורת כלי מובנה — ללא תיבת סימון; שני לחצני פעולה ישירים בצד.
class _BuiltInToolRow extends StatelessWidget {
  final BuiltInToolMeta meta;
  final bool hidden;
  final bool pinnedToNavRail;
  final VoidCallback onToggleHide;
  final VoidCallback onTogglePin;

  const _BuiltInToolRow({
    required this.meta,
    required this.hidden,
    required this.pinnedToNavRail,
    required this.onToggleHide,
    required this.onTogglePin,
  });

  @override
  Widget build(BuildContext context) {
    // SettingsActionTile uses LayoutBuilder internally, which conflicts with
    // Tooltip's OverlayPortal when elements re-activate during layout. Use
    // ListTile directly for all cases.
    return ListTile(
      leading: meta.imageIcon != null
          ? ImageIcon(AssetImage(meta.imageIcon!), size: 24)
          : RtlIcon(meta.icon!),
      title: Text(meta.label, style: AppTextStyles.settingTitle),
      trailing: _buildTrailing(context),
    );
  }

  Row _buildTrailing(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      _toggleIconButton(
        context,
        tooltip: context.settingsText(
          hidden ? 'הצג בממשק' : 'הסתר מהממשק',
        ),
        isSelected: !hidden,
        icon: FluentIcons.eye_off_24_regular,
        selectedIcon: FluentIcons.eye_24_regular,
        onPressed: onToggleHide,
      ),
      AnimatedPinButton(
        tooltip: context.settingsText(
          pinnedToNavRail ? 'הסר מסרגל הניווט' : 'הצמד לסרגל הניווט',
        ),
        isPinned: pinnedToNavRail,
        onPressed: onTogglePin,
      ),
    ],
  );
}

/// עוטף את [row] כיעד שחרור וכמקור גרירה לסידור התוספים מחדש.
class _DraggableSettingsPluginRow extends StatelessWidget {
  final _PluginRow row;
  final ValueChanged<String> onAcceptSource;

  const _DraggableSettingsPluginRow({
    required this.row,
    required this.onAcceptSource,
  });

  @override
  Widget build(BuildContext context) {
    final plugin = row.plugin;
    return DragTarget<String>(
      onWillAcceptWithDetails: (details) => details.data != plugin.pluginId,
      onAcceptWithDetails: (details) => onAcceptSource(details.data),
      builder: (context, candidateData, _) {
        final isHovering = candidateData.isNotEmpty;
        final cs = Theme.of(context).colorScheme;
        // גרירה מכל מקום בכרטיס פעילה תמיד מחוץ למצב בחירה (גם לתוסף מושבת) —
        // כפתורי הפעולה שבתוך הכרטיס תופסים לחיצה קצרה משלהם דרך ה-gesture arena.
        final draggableRow = row.isSelectionMode
            ? row
            : PluginReorderDraggable(
                data: plugin.pluginId,
                feedback: _SettingsDragFeedback(plugin: plugin),
                child: row,
              );
        return Container(
          decoration: isHovering
              ? BoxDecoration(
                  color: AppSurfaces.dragTargetHighlight(cs),
                  border: Border(
                    top: BorderSide(color: cs.primary, width: 2),
                  ),
                )
              : null,
          child: Material(
            color: Colors.transparent,
            child: draggableRow,
          ),
        );
      },
    );
  }
}

class _PluginRow extends StatefulWidget {
  final InstalledPlugin plugin;

  /// תוסף שלא היה בשימוש לאורך זמן.
  final bool unused;
  final double rowMaxWidth;
  final bool isSelectionMode;
  final bool selected;
  final ValueChanged<bool?> onSelectChanged;
  final bool isFirst;
  final bool isLast;
  final VoidCallback? onMoveUp;
  final VoidCallback? onMoveDown;
  final VoidCallback onToggleHide;
  final VoidCallback onTogglePinNavRail;
  final VoidCallback onToggleEnabled;
  final VoidCallback onToggleNetworkAccess;
  final VoidCallback onToggleRunOnStartup;
  final VoidCallback onResetData;
  final VoidCallback onDelete;

  const _PluginRow({
    required this.plugin,
    required this.unused,
    required this.rowMaxWidth,
    required this.isSelectionMode,
    required this.selected,
    required this.onSelectChanged,
    required this.isFirst,
    required this.isLast,
    required this.onMoveUp,
    required this.onMoveDown,
    required this.onToggleHide,
    required this.onTogglePinNavRail,
    required this.onToggleEnabled,
    required this.onToggleNetworkAccess,
    required this.onToggleRunOnStartup,
    required this.onResetData,
    required this.onDelete,
  });

  @override
  State<_PluginRow> createState() => _PluginRowState();
}

class _PluginRowState extends State<_PluginRow> {
  static const double _rowHeight = 72;
  static const double _iconSlot = 44;
  // רוחב שמור לפריט (סמל, כותרת מינימלית, ריפודים) לפני אזור הפעולות.
  static const double _reservedWidth = 190;
  // מרוחב זה יש מקום גם לטקסט השימוש האחרון, לצד כל התגיות בשורה אחת.
  static const double _usageTextWidth = 560;

  bool _isHovering = false;
  final GlobalKey<AppContextMenuRegionState> _menuKey = GlobalKey();

  void _setHovering(bool value) {
    if (_isHovering != value) setState(() => _isHovering = value);
  }

  _StatusBadges _statusBadges(
    InstalledPlugin plugin, {
    required bool disabled,
    bool compact = false,
  }) {
    final lastUsed = PluginUsageTracker.instance.lastUsedOf(plugin.pluginId);
    return _StatusBadges(
      version: plugin.version,
      unused: widget.unused,
      lastUsed: lastUsed == null ? null : pluginLastUsedText(context, lastUsed),
      showUsageText:
          widget.rowMaxWidth >=
          MediaQuery.textScalerOf(context).scale(_usageTextWidth),
      development: plugin.isDevelopment,
      compact: compact,
      disabled: disabled,
      hidden: plugin.hasToolPage && !plugin.showInTools,
      pinnedToNavRail: plugin.hasToolPage && plugin.pinnedToNavRail,
      backgroundOnly: !plugin.hasToolPage,
      networkDeclared: plugin.networkAccessGranted,
      networkRevoked:
          plugin.manifest.networkEnabled && !plugin.networkAccessGranted,
    );
  }

  /// כל פעולות השורה בסדר התצוגה — מקור אמת אחד. מרונדרות גם ככפתורי אייקון
  /// (בריחוף) וגם כפריטי תפריט (בכפתור ⋯ ובלחיצה ימנית).
  List<_RowAction> _actions(BuildContext context) {
    final plugin = widget.plugin;
    final cs = Theme.of(context).colorScheme;
    if (!plugin.savedEnabled) {
      return [
        _RowAction(
          icon: FluentIcons.play_circle_24_regular,
          label: context.settingsText('הפעל'),
          fixedBg: cs.errorContainer,
          fixedFg: cs.onErrorContainer,
          onTap: widget.onToggleEnabled,
        ),
        _RowAction(
          icon: FluentIcons.arrow_reset_24_regular,
          label: context.settingsText('איפוס נתוני התוסף'),
          isDestructive: true,
          onTap: widget.onResetData,
        ),
        _RowAction(
          icon: FluentIcons.delete_24_regular,
          label: context.settingsText('מחק תוסף'),
          isDestructive: true,
          onTap: widget.onDelete,
        ),
      ];
    }
    final update = plugin.hasToolPage
        ? null
        : context.read<PluginUpdatesCubit>().state.updateFor(plugin.pluginId);
    return [
      if (shouldShowUpdateChip(update, plugin.version))
        _RowAction(
          icon: FluentIcons.arrow_sync_24_regular,
          label: context.settingsText('עדכון זמין'),
          onTap: () => context.read<PluginSystemBloc>().add(
            InstallRemotePluginRequested(
              update!.downloadUrl,
              isUserInitiated: true,
              trustToken: update.targetTrustToken,
            ),
          ),
        ),
      if (plugin.manifest.permissions.contains(pluginNetworkAccessPermission))
        _RowAction(
          icon: FluentIcons.globe_prohibited_24_regular,
          selectedIcon: FluentIcons.globe_24_regular,
          selected: plugin.networkAccessGranted,
          label: plugin.networkAccessGranted
              ? context.settingsText('חסימת גישה לרשת')
              : context.settingsText('אישור גישה לרשת'),
          onTap: widget.onToggleNetworkAccess,
        ),
      if (plugin.manifest.permissions.contains(pluginRunOnStartupPermission))
        _RowAction(
          icon: FluentIcons.power_24_regular,
          selectedIcon: FluentIcons.power_24_filled,
          selected: plugin.runOnStartupGranted,
          offBg: cs.errorContainer,
          offFg: cs.onErrorContainer,
          label: plugin.runOnStartupGranted
              ? context.settingsText('ביטול הפעלה ברקע')
              : context.settingsText('אישור הפעלה ברקע'),
          onTap: widget.onToggleRunOnStartup,
        ),
      _RowAction(
        icon: FluentIcons.shield_24_regular,
        label: context.settingsText('ניהול הרשאות'),
        onTap: () => showPluginSettingsDialog(context, plugin),
      ),
      if (plugin.hasToolPage) ...[
        _RowAction(
          icon: plugin.pinnedToNavRail
              ? FluentIcons.pin_24_filled
              : FluentIcons.pin_24_regular,
          isPin: true,
          selected: plugin.pinnedToNavRail,
          label: plugin.pinnedToNavRail
              ? context.settingsText('הסר מסרגל הניווט')
              : context.settingsText('הצמד לסרגל הניווט'),
          onTap: widget.onTogglePinNavRail,
        ),
        _RowAction(
          icon: FluentIcons.eye_off_24_regular,
          selectedIcon: FluentIcons.eye_24_regular,
          selected: plugin.showInTools,
          label: context.settingsText(
            plugin.showInTools ? 'הסתר מהממשק' : 'הצג בממשק',
          ),
          onTap: widget.onToggleHide,
        ),
      ],
      _RowAction(
        icon: FluentIcons.pause_circle_24_regular,
        label: context.settingsText('השבת'),
        onTap: widget.onToggleEnabled,
      ),
      _RowAction(
        icon: FluentIcons.arrow_reset_24_regular,
        label: context.settingsText('איפוס נתוני התוסף'),
        isDestructive: true,
        onTap: widget.onResetData,
      ),
      _RowAction(
        icon: FluentIcons.delete_24_regular,
        label: context.settingsText('מחק תוסף'),
        isDestructive: true,
        onTap: widget.onDelete,
      ),
    ];
  }

  Widget _iconButton(BuildContext context, _RowAction a) {
    if (a.isPin) {
      return AnimatedPinButton(
        isPinned: a.selected,
        tooltip: a.label,
        onPressed: a.onTap,
      );
    }
    if (a.selectedIcon != null) {
      return _toggleIconButton(
        context,
        tooltip: a.label,
        isSelected: a.selected,
        icon: a.icon,
        selectedIcon: a.selectedIcon!,
        offBackgroundColor: a.offBg,
        offForegroundColor: a.offFg,
        onPressed: a.onTap,
      );
    }
    return AppIconButton(
      tooltip: a.label,
      icon: Icon(a.icon),
      backgroundColor: a.fixedBg,
      foregroundColor: a.fixedFg,
      onPressed: a.onTap,
    );
  }

  List<AppContextMenuEntry> _menuEntries(BuildContext context) {
    final actions = _actions(context);
    return [
      for (int i = 0; i < actions.length; i++) ...[
        if (actions[i].isDestructive && i > 0)
          const AppContextMenuEntry.divider(),
        AppContextMenuEntry(
          label: actions[i].label,
          icon: actions[i].displayIcon,
          isDestructive: actions[i].isDestructive,
          onTap: actions[i].onTap,
        ),
      ],
    ];
  }

  Widget _moreButton() => IconButton(
    tooltip: context.settingsText('עוד פעולות'),
    icon: const Icon(FluentIcons.more_horizontal_24_regular),
    onPressed: _openMenu,
  );

  /// פותח את תפריט הפעולות בקצה השורה (מיקום כפתור ⋯) — משמש גם ללחיצה על ⋯
  /// וגם ללחיצה ימנית על הכרטיס.
  void _openMenu() {
    final box = context.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    final isRtl = Directionality.of(context) == TextDirection.rtl;
    final local = Offset(isRtl ? 0 : box.size.width, box.size.height / 2);
    _menuKey.currentState?.openMenuAt(box.localToGlobal(local));
  }

  /// "הזז למעלה/למטה" במצב בחירה. כשאין מקום לשני כפתורי הטקסט (חלון צר או
  /// הגדלת טקסט) הם הופכים לכפתורי אייקון עם אותו טקסט ברמז; אחרת הכפתורים
  /// ממלאים את כל רוחב השורה ודוחפים החוצה את שם התוסף.
  Widget _moveButtons(BuildContext context) {
    final up = context.settingsText('הזז למעלה');
    final down = context.settingsText('הזז למטה');
    final textWidth = MediaQuery.textScalerOf(context).scale(2 * 140.0 + 8);
    if (widget.rowMaxWidth - _reservedWidth >= textWidth) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          ActionButton.ghost(
            icon: FluentIcons.arrow_up_24_regular,
            text: up,
            onPressed: widget.isFirst ? null : widget.onMoveUp,
          ),
          const SizedBox(width: 8),
          ActionButton.ghost(
            icon: FluentIcons.arrow_down_24_regular,
            text: down,
            onPressed: widget.isLast ? null : widget.onMoveDown,
          ),
        ],
      );
    }
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          tooltip: up,
          icon: const Icon(FluentIcons.arrow_up_24_regular),
          onPressed: widget.isFirst ? null : widget.onMoveUp,
        ),
        IconButton(
          tooltip: down,
          icon: const Icon(FluentIcons.arrow_down_24_regular),
          onPressed: widget.isLast ? null : widget.onMoveDown,
        ),
      ],
    );
  }

  /// אזור הפעולות של תוסף פעיל. מצב רגיל: כפתור ⋯ בלבד. בריחוף: האייקונים
  /// שנכנסים ברוחב הזמין לפי הסדר, ואם חלקם לא נכנסים — כפתור ⋯ לשאר.
  Widget _enabledTrailing(BuildContext context) {
    if (!_isHovering) return _moreButton();
    final actions = _actions(context);
    final available = widget.rowMaxWidth - _reservedWidth;
    final capacity = (available / _iconSlot).floor().clamp(0, actions.length);
    if (capacity >= actions.length) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [for (final a in actions) _iconButton(context, a)],
      );
    }
    final visibleCount = (capacity - 1).clamp(0, actions.length);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final a in actions.take(visibleCount)) _iconButton(context, a),
        _moreButton(),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final plugin = widget.plugin;
    // פעולת "עדכון זמין" נגזרת מהקוביט — צריך להיבנות מחדש כשהבדיקה מסתיימת.
    if (!plugin.hasToolPage) context.watch<PluginUpdatesCubit>();
    final icon =
        pluginIconFromName(plugin.manifest.toolTabIconName) ??
        FluentIcons.puzzle_piece_24_regular;
    final disabled = !widget.isSelectionMode && !plugin.savedEnabled;
    final showDragHint = !widget.isSelectionMode && _isHovering;
    final trustMark = context.select<PluginUpdatesCubit, PluginTrustMark>(
      (cubit) => cubit.state.trustMarkFor(plugin),
    );

    final tile = SizedBox(
      height: _rowHeight,
      child: ListTile(
        // במצב בחירה לחיצה על השורה מסמנת אותה, ולכן ריחוף כמו בכל שורה
        // לחיצה (DD-06, q10 שאלה 3).
        hoverColor: widget.isSelectionMode
            ? AppSurfaces.hoverRow(Theme.of(context).colorScheme)
            : null,
        leading: widget.isSelectionMode
            ? SizedBox(
                width: 24,
                height: 24,
                child: Checkbox(
                  value: widget.selected,
                  onChanged: widget.onSelectChanged,
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
              )
            : showDragHint
            ? Tooltip(
                message: context.settingsText('גרור ושחרר לשינוי סדר'),
                child: Icon(FluentIcons.re_order_dots_vertical_24_regular),
              )
            : RtlIcon(icon),
        title: Row(
          children: [
            Flexible(
              child: Text(
                plugin.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            PluginTrustDot(mark: trustMark),
          ],
        ),
        subtitle: widget.isSelectionMode
            ? _statusBadges(plugin, disabled: !plugin.savedEnabled)
            : disabled || _isHovering
            ? _statusBadges(plugin, disabled: false, compact: true)
            : _statusBadges(plugin, disabled: false),
        trailing: widget.isSelectionMode
            ? _moveButtons(context)
            : disabled
            ? Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final a in _actions(context)) _iconButton(context, a),
                ],
              )
            : _enabledTrailing(context),
        onTap: widget.isSelectionMode
            ? () => widget.onSelectChanged(!widget.selected)
            : () => showPluginSettingsDialog(context, plugin),
      ),
    );

    final hoverable = MouseRegion(
      onEnter: (_) => _setHovering(true),
      onExit: (_) => _setHovering(false),
      child: tile,
    );

    if (widget.isSelectionMode) return hoverable;
    // התפריט נפתח מכפתור ⋯ שבקצה השורה — בלחיצה עליו וגם בלחיצה ימנית על הכרטיס.
    return Stack(
      children: [
        Listener(
          behavior: HitTestBehavior.translucent,
          onPointerDown: (event) {
            if (event.buttons == kSecondaryButton) _openMenu();
          },
          child: hoverable,
        ),
        // מארח בלבד את מנגנון התפריט; הפתיחה מתבצעת ידנית דרך _openMenu.
        AppContextMenuRegion(
          key: _menuKey,
          menuBuilder: (_, _) => _menuEntries(context),
          child: const SizedBox.shrink(),
        ),
      ],
    );
  }
}

/// תיאור פעולה בשורת תוסף. משמש מקור אמת יחיד — מרונדר גם ככפתור אייקון וגם
/// כפריט תפריט. [selectedIcon] הופך את הפעולה לטוגל דו-מצבי.
class _RowAction {
  final IconData icon;
  final IconData? selectedIcon;
  final bool selected;
  final Color? offBg;
  final Color? offFg;
  final Color? fixedBg;
  final Color? fixedFg;
  final bool isPin;
  final bool isDestructive;
  final String label;
  final VoidCallback onTap;

  const _RowAction({
    required this.icon,
    required this.label,
    required this.onTap,
    this.selectedIcon,
    this.selected = false,
    this.offBg,
    this.offFg,
    this.fixedBg,
    this.fixedFg,
    this.isPin = false,
    this.isDestructive = false,
  });

  IconData get displayIcon =>
      selectedIcon != null && selected ? selectedIcon! : icon;
}

/// תגיות סטטוס לשורת תוסף. כל התגיות באותו צבע (cs.surfaceContainerHighest),
/// למעט "מושבת" ו"מנותק מהרשת" שמודגשות ב-cs.errorContainer.
class _StatusBadges extends StatelessWidget {
  final String? version;
  final bool development;

  /// תוסף שלא היה בשימוש לאורך זמן, ותיאור השימוש האחרון אם נרשם.
  final bool unused;
  final String? lastUsed;

  /// האם יש מקום לטקסט; בשורה צרה הפירוט רק ברמז של התגית.
  final bool showUsageText;
  final bool compact;
  final bool disabled;
  final bool hidden;
  final bool pinnedToNavRail;
  final bool backgroundOnly;
  final bool networkDeclared;
  final bool networkRevoked;

  const _StatusBadges({
    this.version,
    this.development = false,
    this.unused = false,
    this.lastUsed,
    this.showUsageText = false,
    this.compact = false,
    this.disabled = false,
    this.hidden = false,
    this.pinnedToNavRail = false,
    this.backgroundOnly = false,
    this.networkDeclared = false,
    this.networkRevoked = false,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final chips = <Widget>[];
    if (version != null) {
      chips.add(Text('v$version', style: AppTextStyles.settingSubtitle));
    }
    if (development) chips.add(const PluginDevBadge());
    if (!compact && unused) {
      final details = [
        context.settingsText(
          'ללא שימוש במשך 30 ימי שימוש באוצריא',
        ),
        ?lastUsed,
      ].join('\n');
      chips.add(
        showUsageText
            ? MetaChip(
                label: context.settingsText('לא בשימוש'),
                icon: FluentIcons.clock_24_regular,
                tone: MetaChipTone.warning,
                size: MetaChipSize.small,
                tooltip: details,
              )
            : _badge(
                context,
                details,
                AppSurfaces.warningContainer(context),
                AppSurfaces.onWarningContainer(context),
                FluentIcons.clock_24_regular,
              ),
      );
    }
    if (!compact && showUsageText && lastUsed != null) {
      chips.add(Text(lastUsed!, style: AppTextStyles.settingSubtitle));
    }
    if (!compact && disabled) {
      chips.add(
        _badge(
          context,
          context.settingsText('מושבת'),
          cs.errorContainer,
          cs.onErrorContainer,
          FluentIcons.pause_circle_24_regular,
        ),
      );
    }
    if (!compact && hidden) {
      chips.add(
        _badge(
          context,
          context.settingsText('מוסתר'),
          cs.surfaceContainerHighest,
          cs.onSurfaceVariant,
          FluentIcons.eye_off_24_regular,
        ),
      );
    }
    if (!compact && backgroundOnly) {
      chips.add(
        _badge(
          context,
          context.settingsText('ללא ממשק'),
          cs.surfaceContainerHighest,
          cs.onSurfaceVariant,
          FluentIcons.code_24_regular,
        ),
      );
    }
    if (!compact && pinnedToNavRail) {
      chips.add(
        _badge(
          context,
          context.settingsText('בסרגל ניווט'),
          cs.surfaceContainerHighest,
          cs.onSurfaceVariant,
          FluentIcons.pin_24_regular,
        ),
      );
    }
    if (!compact && networkDeclared) {
      chips.add(
        _badge(
          context,
          context.settingsText('משתמש ברשת'),
          cs.surfaceContainerHighest,
          cs.onSurfaceVariant,
          FluentIcons.globe_24_regular,
        ),
      );
    }
    if (!compact && networkRevoked) {
      chips.add(
        _badge(
          context,
          context.settingsText('מנותק מהרשת'),
          cs.errorContainer,
          cs.onErrorContainer,
          FluentIcons.globe_prohibited_24_regular,
        ),
      );
    }
    if (chips.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: EdgeInsets.only(top: compact ? 0 : 4),
      child: Wrap(
        spacing: AppTokens.spaceSM,
        runSpacing: AppTokens.spaceSM,
        children: chips,
      ),
    );
  }

  Widget _badge(
    BuildContext context,
    String tooltip,
    Color bg,
    Color fg,
    IconData icon,
  ) {
    return Tooltip(
      message: tooltip,
      child: Container(
        padding: const EdgeInsets.all(5),
        decoration: BoxDecoration(color: bg, shape: BoxShape.circle),
        child: RtlIcon(icon, size: 14, color: fg),
      ),
    );
  }
}

class _AnimatedPluginMoveWrapper extends StatefulWidget {
  final Widget child;

  const _AnimatedPluginMoveWrapper({
    super.key,
    required this.child,
  });

  @override
  State<_AnimatedPluginMoveWrapper> createState() =>
      _AnimatedPluginMoveWrapperState();
}

class _AnimatedPluginMoveWrapperState extends State<_AnimatedPluginMoveWrapper>
    with SingleTickerProviderStateMixin {
  static const _moveDuration = Duration(milliseconds: 450);

  late final AnimationController _ctrl;
  late final Animation<double> _progress;
  bool _movedUp = true;

  void playAnimation({required bool movedUp}) {
    _movedUp = movedUp;
    _ctrl.duration = AppMotion.controller(_moveDuration);
    _ctrl.forward(from: 0);
  }

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      duration: AppMotion.controller(_moveDuration),
      vsync: this,
      value: 1.0,
    );
    _progress = CurvedAnimation(parent: _ctrl, curve: Curves.easeOut);
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final slideSign = _movedUp ? 1.0 : -1.0;
    return AnimatedBuilder(
      animation: _progress,
      builder: (context, child) {
        final t = _progress.value;
        final slideY = slideSign * 0.25 * (1.0 - t);
        final shadowAlpha = 0.28 * (1.0 - t);
        final bgAlpha = 0.10 * (1.0 - t);
        return FractionalTranslation(
          translation: Offset(0, slideY),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: cs.surfaceContainerHighest.withValues(alpha: bgAlpha),
              boxShadow: [
                BoxShadow(
                  color: cs.shadow.withValues(alpha: shadowAlpha),
                  blurRadius: 8.0 * (1.0 - t),
                  offset: Offset(0, 4.0 * (1.0 - t)),
                ),
              ],
            ),
            child: child,
          ),
        );
      },
      child: widget.child,
    );
  }
}

class _SettingsDragFeedback extends StatelessWidget {
  final InstalledPlugin plugin;

  const _SettingsDragFeedback({required this.plugin});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Material(
      color: Colors.transparent,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: cs.surfaceContainerHighest,
          borderRadius: AppTokens.borderRadiusAll,
          boxShadow: AppShadows.floating(cs),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            RtlIcon(
              pluginIconFromName(plugin.manifest.toolTabIconName) ??
                  FluentIcons.puzzle_piece_24_regular,
            ),
            const SizedBox(width: 8),
            Text(
              plugin.name,
              style: const TextStyle(fontWeight: FontWeight.w500),
            ),
          ],
        ),
      ),
    );
  }
}
