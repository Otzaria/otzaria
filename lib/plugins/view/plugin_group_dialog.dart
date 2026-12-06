import 'dart:async';

import 'package:collection/collection.dart';
import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/core/messages/plugin_messages.dart';
import 'package:otzaria/plugins/bloc/plugin_system_bloc.dart';
import 'package:otzaria/plugins/bloc/plugin_system_event.dart';
import 'package:otzaria/plugins/bloc/plugin_system_state.dart';
import 'package:otzaria/plugins/models/installed_plugin.dart';
import 'package:otzaria/plugins/models/plugin_group.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/plugins/utils/plugin_icon_resolver.dart';
import 'package:otzaria/plugins/view/widgets/plugin_group_member_tile.dart';
import 'package:otzaria/tools/view/tool_tile_metrics.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_event.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/tools/built_in_tools_catalog.dart';
import 'package:otzaria/widgets/controls/action_buttons.dart';
import 'package:otzaria/widgets/dialogs/app_dialog_frame.dart';
import 'package:otzaria/widgets/dialogs/dialogs_exports.dart';
import 'package:otzaria/widgets/feedback/app_info_banner.dart';
import 'package:otzaria/widgets/feedback/otzaria_empty_state.dart';
import 'package:otzaria/widgets/layout/meta_chip.dart';
import 'package:otzaria/widgets/text/otzaria_search_field.dart';
import 'package:otzaria/widgets/text/rtl_text_field.dart';

/// יצירה או עריכה של קבוצה, עם בחירה מרובה ושמירה לפני סגירה.
/// קבוצה קיימת קובעת את המקטע; אחרת הוא נלקח מ-[section].
Future<void> showPluginGroupEditor(
  BuildContext context, {
  PluginGroup? group,
  PluginGroupSection section = PluginGroupSection.plugins,
  List<String> initialPluginIds = const [],
}) async {
  final bloc = context.read<PluginSystemBloc>();
  final state = bloc.state;
  if (state is! PluginSystemLoaded || !state.groupsLoaded) return;
  final groupSection = group?.section ?? section;
  final settingsBloc = groupSection == PluginGroupSection.tools
      ? context.read<SettingsBloc>()
      : null;
  await showDialogUntilTornDown<void>(
    context: context,
    builder: settingsDialogBuilder(
      context,
      (_) => PluginGroupEditor(
        group: group,
        section: groupSection,
        plugins: state.plugins,
        builtInToolsOrder: settingsBloc?.state.builtInToolsOrder ?? const [],
        hiddenBuiltInToolIds:
            settingsBloc?.state.hiddenBuiltInToolIds ?? const {},
        groups: state.groups,
        initialPluginIds: initialPluginIds,
        onSave: (name, pluginIds) async {
          final completion = Completer<void>();
          if (bloc.isClosed) throw StateError('Bloc closed');
          bloc.add(
            group == null
                ? CreatePluginGroupRequested(
                    name: name,
                    pluginIds: pluginIds,
                    section: groupSection,
                    completion: completion,
                  )
                : UpdatePluginGroupRequested(
                    groupId: group.id,
                    name: name,
                    pluginIds: pluginIds,
                    section: groupSection,
                    expectedGroup: group,
                    completion: completion,
                  ),
          );
          await completion.future;
          // ביצירה החבר הראשון הוא העוגן, כמו בקבוצת תוספים.
          if (settingsBloc != null) {
            _moveBuiltInToolsToEnd(
              settingsBloc,
              group == null
                  ? pluginIds.skip(1)
                  : pluginIds.where((id) => !group.pluginIds.contains(id)),
            );
          }
        },
      ),
    ),
  );
}

/// חבר שמצטרף לקבוצת כלים עובר לסוף סדר הכלים, כדי שהקבוצה לא תזוז למקומו.
void _moveBuiltInToolsToEnd(SettingsBloc bloc, Iterable<String> toolIds) {
  if (bloc.isClosed || toolIds.isEmpty) return;
  final current = bloc.state.builtInToolsOrder;
  final next = builtInToolIdsMovedToEnd(current, toolIds);
  if (!const ListEquality<String>().equals(current, next)) {
    bloc.add(UpdateBuiltInToolsOrder(next));
  }
}

/// מעביר פריט לקבוצה ([groupId] ריק = מוציא ממנה). מחזיר אם השמירה הצליחה.
Future<bool> movePluginGroupMember(
  BuildContext context, {
  required String memberId,
  required String? groupId,
  required PluginGroupSection section,
}) async {
  final bloc = context.read<PluginSystemBloc>();
  final settingsBloc = section == PluginGroupSection.tools && groupId != null
      ? context.read<SettingsBloc>()
      : null;
  if (bloc.isClosed) return false;
  final completion = Completer<void>();
  bloc.add(
    MovePluginToGroupRequested(
      pluginId: memberId,
      groupId: groupId,
      section: section,
      completion: completion,
    ),
  );
  try {
    await completion.future;
  } catch (_) {
    UiSnack.showError(PluginMessages.pluginGroupSaveFailed);
    return false;
  }
  if (settingsBloc != null) _moveBuiltInToolsToEnd(settingsBloc, [memberId]);
  return true;
}

/// בורר יעד עם חלופה ליצירת קבוצה חדשה, גם ללא גרירה.
Future<void> showMovePluginToGroupDialog(
  BuildContext context,
  String pluginId, {
  PluginGroupSection section = PluginGroupSection.plugins,
}) async {
  final bloc = context.read<PluginSystemBloc>();
  final state = bloc.state;
  if (state is! PluginSystemLoaded || !state.groupsLoaded) return;
  final groups = state.groups.where((group) => group.section == section);
  final current = groups.firstWhereOrNull(
    (group) => group.pluginIds.contains(pluginId),
  );
  final destination = await showSelectionDialog<_GroupDestination>(
    context: context,
    title: context.settingsText('העבר לקבוצה'),
    icon: FluentIcons.folder_24_regular,
    items: [
      SelectionItem(
        label: context.settingsText('קבוצה חדשה'),
        value: const _GroupDestination(create: true),
      ),
      if (current != null)
        SelectionItem(
          label: context.settingsText('ללא קבוצה'),
          value: const _GroupDestination(),
        ),
      for (final group in groups)
        if (group.id != current?.id)
          SelectionItem(
            label: group.name,
            value: _GroupDestination(groupId: group.id),
          ),
    ],
  );
  if (destination == null || !context.mounted || bloc.isClosed) return;
  if (destination.create) {
    await showPluginGroupEditor(
      context,
      section: section,
      initialPluginIds: [pluginId],
    );
    return;
  }
  await movePluginGroupMember(
    context,
    memberId: pluginId,
    groupId: destination.groupId,
    section: section,
  );
}

class _GroupDestination {
  const _GroupDestination({this.groupId, this.create = false});

  final String? groupId;
  final bool create;
}

/// רוחב קובייה מרבי, קרוב לקוביית לוח הכלים; בחלון רחב נוספות עמודות במקום שהקוביות יגדלו.
const double _maxPickerTileExtent = 112;

/// מרווח ביטחון לעיגול גובה השורות של הגופן.
const double _tileExtentSlack = 2;

/// פריט שאפשר לבחור לקבוצה — תוסף או כלי מובנה, לפי מקטע הקבוצה.
class _GroupCandidate {
  const _GroupCandidate({
    required this.id,
    required this.title,
    this.icon,
    this.imageIcon,
    this.disabled = false,
    this.hidden = false,
    this.searchName,
  });

  final String id;
  final String title;
  final IconData? icon;
  final String? imageIcon;
  final bool disabled;
  final bool hidden;
  final String? searchName;
}

/// עורך קבוצות אישי; השינויים נשארים בטופס עד להצלחת השמירה.
/// מוצגים רק פריטים מהמקטע של הקבוצה.
class PluginGroupEditor extends StatefulWidget {
  const PluginGroupEditor({
    super.key,
    this.group,
    this.section = PluginGroupSection.plugins,
    this.plugins = const [],
    this.builtInToolsOrder = const [],
    this.hiddenBuiltInToolIds = const {},
    required this.groups,
    this.initialPluginIds = const [],
    required this.onSave,
  });

  final PluginGroup? group;
  final PluginGroupSection section;
  final List<InstalledPlugin> plugins;
  final List<String> builtInToolsOrder;
  final Set<String> hiddenBuiltInToolIds;
  final List<PluginGroup> groups;
  final List<String> initialPluginIds;
  final Future<void> Function(String name, List<String> pluginIds) onSave;

  @override
  State<PluginGroupEditor> createState() => _PluginGroupEditorState();
}

class _PluginGroupEditorState extends State<PluginGroupEditor> {
  late final _name = TextEditingController(text: widget.group?.name ?? '');
  final _search = TextEditingController();
  final _nameFocus = FocusNode();
  final _dirty = ValueNotifier(false);
  late final _initialIds = List<String>.of(
    widget.group?.pluginIds ?? widget.initialPluginIds,
  );
  late final _selected = _initialIds.toSet();
  late final _isTools = widget.section == PluginGroupSection.tools;
  late final _candidates = _isTools
      ? [
          for (final meta in orderedBuiltInTools(widget.builtInToolsOrder))
            _GroupCandidate(
              id: meta.toolId,
              title: meta.label,
              icon: meta.icon,
              imageIcon: meta.imageIcon,
              hidden: widget.hiddenBuiltInToolIds.contains(meta.toolId),
            ),
        ]
      : [
          for (final plugin in widget.plugins)
            if (plugin.hasToolPage)
              _GroupCandidate(
                id: plugin.pluginId,
                title: plugin.manifest.toolTabTitle,
                searchName: plugin.name,
                icon:
                    pluginIconFromName(plugin.manifest.toolTabIconName) ??
                    FluentIcons.puzzle_piece_24_regular,
                disabled: !plugin.savedEnabled,
                hidden: !plugin.showInTools,
              ),
        ];
  late final _groupsByMemberId = {
    for (final group in widget.groups)
      if (group.section == widget.section)
        for (final id in group.pluginIds) id: group,
  };
  String? _nameError;
  String? _saveError;
  bool _saving = false;

  @override
  void dispose() {
    _name.dispose();
    _search.dispose();
    _nameFocus.dispose();
    _dirty.dispose();
    super.dispose();
  }

  void _updateDirty() {
    _dirty.value =
        _name.text != (widget.group?.name ?? '') ||
        !const SetEquality<String>().equals(_selected, _initialIds.toSet());
  }

  void _toggle(String id) {
    if (_saving) return;
    setState(() {
      if (!_selected.remove(id)) _selected.add(id);
      _updateDirty();
    });
  }

  Future<void> _save() async {
    if (_saving) return;
    final name = _name.text.trim();
    final nameError = name.isEmpty
        ? context.settingsText('הזן שם לקבוצה')
        : widget.groups.any(
            (group) =>
                group.id != widget.group?.id &&
                group.name.toLowerCase() == name.toLowerCase(),
          )
        ? context.settingsText('כבר קיימת קבוצה בשם זה')
        : null;
    if (nameError != null) {
      setState(() => _nameError = nameError);
      _nameFocus.requestFocus();
      if (_nameFocus.context case final fieldContext?
          when fieldContext.mounted) {
        unawaited(Scrollable.ensureVisible(fieldContext, alignment: 1));
      }
      return;
    }
    setState(() {
      _saving = true;
      _nameError = null;
      _saveError = null;
    });
    final ids = <String>{
      for (final id in _initialIds)
        if (_selected.contains(id)) id,
      for (final candidate in _candidates)
        if (_selected.contains(candidate.id)) candidate.id,
    }.toList();
    try {
      await widget.onSave(name, ids);
      if (mounted) Navigator.of(context).pop();
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _saveError = error is PluginGroupChanged
            ? context.settingsText(
                'הקבוצה השתנתה בחלון אחר. סגור ופתח את העריכה מחדש.',
              )
            : error is PluginGroupNameInUse
            ? context.settingsText('כבר קיימת קבוצה בשם זה')
            : context.settingsText(PluginMessages.pluginGroupSaveFailed);
      });
    }
  }

  Widget _buildGrid(
    List<_GroupCandidate> candidates,
    String Function(_GroupCandidate) titleOf,
  ) {
    // גובה קבוע לאייקון ולשתי שורות השם בהגדלת הטקסט; חלון נמוך גולל ולא מכווץ.
    final tileExtent =
        AppTokens.spaceXS * 3 +
        ToolTileMetrics.maxIconSize +
        ToolTileMetrics.labelBlockHeightFor(MediaQuery.textScalerOf(context)) +
        _tileExtentSlack;
    return SliverGrid(
      gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: _maxPickerTileExtent,
        mainAxisSpacing: AppTokens.spaceSM,
        crossAxisSpacing: AppTokens.spaceSM,
        mainAxisExtent: tileExtent,
      ),
      delegate: SliverChildBuilderDelegate(
        childCount: candidates.length,
        (context, index) {
          final candidate = candidates[index];
          final group = _groupsByMemberId[candidate.id];
          return PluginGroupMemberTile(
            key: ValueKey('group-member-${candidate.id}'),
            title: titleOf(candidate),
            icon: candidate.icon,
            imageIcon: candidate.imageIcon,
            selected: _selected.contains(candidate.id),
            details: [
              if (group != null)
                context.settingsText(
                  'בקבוצה: {name}',
                  args: {'name': group.name},
                ),
              if (candidate.disabled) context.settingsText('מושבת'),
              if (candidate.hidden) context.settingsText('מוסתר מלוח הכלים'),
            ],
            status: group != null && group.id != widget.group?.id
                ? PluginGroupMemberStatus.inOtherGroup
                : candidate.hidden
                ? PluginGroupMemberStatus.hidden
                : candidate.disabled
                ? PluginGroupMemberStatus.disabled
                : PluginGroupMemberStatus.none,
            onToggle: _saving ? null : () => _toggle(candidate.id),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final query = _search.text.trim().toLowerCase();
    String titleOf(_GroupCandidate candidate) =>
        _isTools ? context.settingsText(candidate.title) : candidate.title;
    final candidates = _candidates
        .where(
          (candidate) =>
              titleOf(candidate).toLowerCase().contains(query) ||
              (candidate.searchName?.toLowerCase().contains(query) ?? false),
        )
        .toList();
    return AppDialogFrame(
      title: context.settingsText(
        widget.group == null ? 'קבוצה חדשה' : 'עריכת קבוצה',
      ),
      icon: FluentIcons.folder_24_regular,
      size: AppDialogSize.large,
      height: MediaQuery.sizeOf(context).height * AppDialogSize.maxHeightFactor,
      closeEnabled: !_saving,
      isDirty: _dirty,
      confirmDiscard: confirmDiscardChanges,
      handleEnterKey: false,
      actions: [
        ActionButton.neutral(
          text: context.settingsText('ביטול'),
          onPressed: _saving ? null : () => Navigator.of(context).maybePop(),
        ),
        ActionButton.recommended(
          text: context.settingsText('שמור'),
          isLoading: _saving,
          onPressed: _saving ? null : _save,
        ),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: FocusTraversalGroup(
              policy: ReadingOrderTraversalPolicy(),
              child: CustomScrollView(
                slivers: [
                  SliverToBoxAdapter(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        RtlTextField(
                          key: const ValueKey('plugin-group-name'),
                          controller: _name,
                          focusNode: _nameFocus,
                          autofocus: true,
                          enabled: !_saving,
                          inputFormatters: [
                            LengthLimitingTextInputFormatter(
                              PluginGroup.maxNameLength,
                            ),
                          ],
                          decoration: InputDecoration(
                            labelText: context.settingsText('שם הקבוצה'),
                            hintText: context.settingsText(
                              'למשל: חזרות, כתיבה או עיון',
                            ),
                            errorText: _nameError,
                          ),
                          onChanged: (_) {
                            _updateDirty();
                            if (_nameError != null) {
                              setState(() => _nameError = null);
                            }
                          },
                        ),
                        const SizedBox(height: AppTokens.spaceMD),
                        Text(
                          _isTools
                              ? context.settingsText(
                                  'בחר את הכלים שיופיעו בקבוצה',
                                )
                              : context.settingsText(
                                  'בחר את התוספים שיופיעו בקבוצה',
                                ),
                          style: Theme.of(context).textTheme.titleSmall,
                        ),
                        const SizedBox(height: AppTokens.spaceSM),
                        OtzariaSearchField(
                          key: const ValueKey('plugin-group-search'),
                          controller: _search,
                          hintText: _isTools
                              ? context.settingsText('חיפוש כלי')
                              : context.settingsText('חיפוש תוסף'),
                          onChanged: (_) => setState(() {}),
                          onClear: () => setState(() {}),
                        ),
                        const SizedBox(height: AppTokens.spaceSM),
                        Align(
                          alignment: AlignmentDirectional.centerStart,
                          child: MetaChip(
                            icon: _isTools
                                ? FluentIcons.toolbox_24_regular
                                : FluentIcons.puzzle_piece_24_regular,
                            label: _isTools
                                ? context.settingsText(
                                    'נבחרו {count} כלים',
                                    args: {'count': _selected.length},
                                  )
                                : context.settingsText(
                                    'נבחרו {count} תוספים',
                                    args: {'count': _selected.length},
                                  ),
                          ),
                        ),
                        const SizedBox(height: AppTokens.spaceSM),
                      ],
                    ),
                  ),
                  if (candidates.isEmpty)
                    SliverFillRemaining(
                      hasScrollBody: false,
                      child: OtzariaEmptyState(
                        icon: _isTools
                            ? FluentIcons.toolbox_24_regular
                            : FluentIcons.puzzle_piece_24_regular,
                        title: _isTools
                            ? context.settingsText(
                                query.isEmpty
                                    ? 'אין כלים לבחירה'
                                    : 'לא נמצאו כלים',
                              )
                            : context.settingsText(
                                query.isEmpty
                                    ? 'אין תוספים לבחירה'
                                    : 'לא נמצאו תוספים',
                              ),
                      ),
                    )
                  else
                    _buildGrid(candidates, titleOf),
                ],
              ),
            ),
          ),
          if (_saveError != null) ...[
            const SizedBox(height: AppTokens.spaceSM),
            AppInfoBanner(
              tone: AppInfoBannerTone.error,
              message: _saveError!,
            ),
          ],
        ],
      ),
    );
  }
}
