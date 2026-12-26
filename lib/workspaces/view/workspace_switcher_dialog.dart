import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:otzaria/theme/app_tokens.dart';
import 'package:otzaria/theme/app_surfaces.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/widgets/dialogs/app_dialog_frame.dart';
import 'package:otzaria/widgets/dialogs/dialog_panel_scope.dart';
import 'package:otzaria/widgets/lists/compact_list_row.dart';
import 'package:otzaria/workspaces/bloc/workspace_bloc.dart';
import 'package:otzaria/workspaces/bloc/workspace_event.dart';
import 'package:otzaria/workspaces/bloc/workspace_state.dart';
import 'package:otzaria/workspaces/workspace.dart';
import 'package:otzaria/workspaces/workspace_delete_cleanup.dart';
import 'package:otzaria/navigation/bloc/navigation_bloc.dart';
import 'package:otzaria/navigation/bloc/navigation_event.dart';
import 'package:otzaria/navigation/bloc/navigation_state.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_state.dart';
import 'package:otzaria/tabs/models/tab.dart';
import 'package:otzaria/tabs/utils/confirm_close_tabs.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/core/windowing/app_window_keys.dart';
import 'package:otzaria/core/messages/notes_messages.dart';
import 'package:otzaria/utils/text/text_manipulation.dart';
import 'package:otzaria/widgets/text/otzaria_search_field.dart';
import 'package:otzaria/widgets/text/rtl_text_field.dart';
import 'package:otzaria/widgets/feedback/loading_indicator.dart';
import 'package:otzaria/widgets/widgets_exports.dart';
import 'package:otzaria_icons/otzaria_icons.dart';

bool get _isTouchPlatform => switch (defaultTargetPlatform) {
  TargetPlatform.android || TargetPlatform.iOS => true,
  _ => false,
};

class WorkspaceSwitcherDialog extends StatefulWidget {
  const WorkspaceSwitcherDialog({super.key});

  @override
  State<WorkspaceSwitcherDialog> createState() =>
      _WorkspaceSwitcherDialogState();
}

class _WorkspaceSwitcherDialogState extends State<WorkspaceSwitcherDialog> {
  /// הרוחב המזערי של אריח: ב־720 של דיאלוג גדול נכנסות 3 עמודות.
  static const double _minTileWidth = 200;

  /// הריבוע שסביב ה־+ באריח "שולחן עבודה חדש".
  static const double _newTileIconBox = 100;

  bool _switchPending = false;
  String? _renaming;
  final _search = TextEditingController();
  late final _searchFocus = FocusNode(onKeyEvent: _handleSearchKey);
  final _firstTileFocus = FocusNode(debugLabel: 'firstWorkspaceTile');
  final _gridScroll = ScrollController();
  String _query = '';

  @override
  void initState() {
    super.initState();
    context.read<WorkspaceBloc>().add(LoadWorkspaces());
  }

  @override
  void dispose() {
    _search.dispose();
    _searchFocus.dispose();
    _firstTileFocus.dispose();
    _gridScroll.dispose();
    super.dispose();
  }

  List<Workspace> _matching(List<Workspace> all) {
    final query = _normalize(_query);
    return query.isEmpty
        ? all
        : all.where((w) => _normalize(w.name).contains(query)).toList();
  }

  /// שדה טקסט חד־שורתי בולע את חצי הניווט, ולכן החץ למטה מעביר את הפוקוס
  /// לאריחים ידנית; משם החיצים ו-Enter פועלים כרגיל.
  KeyEventResult _handleSearchKey(FocusNode _, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    if (event.logicalKey != LogicalKeyboardKey.arrowDown) {
      return KeyEventResult.ignored;
    }
    if (_gridScroll.hasClients && _gridScroll.offset > 0) {
      _gridScroll.jumpTo(0);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _searchFocus.hasPrimaryFocus) _focusFirstTile();
      });
    } else {
      _focusFirstTile();
    }
    return KeyEventResult.handled;
  }

  void _focusFirstTile() {
    if (_firstTileFocus.context != null) _firstTileFocus.requestFocus();
  }

  /// Enter בשדה החיפוש פותח את השולחן הראשון שנמצא.
  void _openFirstMatch() {
    // פעולת השליחה של שדה הטקסט משחררת את הפוקוס כברירת מחדל.
    if (!_isTouchPlatform) _searchFocus.requestFocus();
    if (_normalize(_query).isEmpty) return;
    final state = context.read<WorkspaceBloc>().state;
    final matches = _matching(state.workspaces);
    if (matches.isNotEmpty) _openWorkspace(context, matches.first);
  }

  /// בלי ניקוד ובלי הבדל אותיות גדולות, כמו בשאר שדות הסינון.
  static String _normalize(String text) =>
      removeVolwels(text).toLowerCase().trim();

  @override
  Widget build(BuildContext context) {
    return AppDialogFrame(
      title: 'שולחנות עבודה',
      icon: OtzariaIcons.lectern_24_regular,
      size: AppDialogSize.large,
      // גובה קבוע, כדי ששדה החיפוש לא יזוז בזמן ההקלדה (§3.1).
      height: MediaQuery.sizeOf(context).height * AppDialogSize.maxHeightFactor,
      // כמו בסימניות ובהיסטוריה: הכרטיסים בהירים מגוף הדיאלוג.
      backgroundColor: AppSurfaces.cardDialogBackground(context),
      child: BlocBuilder<WorkspaceBloc, WorkspaceState>(
        builder: (context, state) {
          if (state.isLoading) {
            return DialogPanelScope.isShrinkToContent(context)
                ? const SizedBox(height: 140, child: LoadingIndicator())
                : const LoadingIndicator();
          }

          if (state.error != null) {
            return OtzariaErrorState(
              title: 'לא ניתן לטעון את שולחנות העבודה',
              details: state.error,
            );
          }

          final liveTabs = context.select(
            (TabsBloc bloc) => bloc.state.tabs,
          );
          final workspaces = _matching(state.workspaces);
          if (DialogPanelScope.isCompactList(context)) {
            return _buildCompactList(context, state, workspaces, liveTabs);
          }
          final grid = LayoutBuilder(
            builder: (context, constraints) {
              // מספר עמודות לפי הרוחב הזמין; במסך צר יורד ל-1-2 עמודות
              final crossAxisCount = (constraints.maxWidth / _minTileWidth)
                  .floor()
                  .clamp(1, 3);
              return GridView.builder(
                controller: _gridScroll,
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: crossAxisCount,
                  crossAxisSpacing: AppTokens.spaceMD,
                  mainAxisSpacing: AppTokens.spaceMD,
                  // האריח גבוה יותר כשהטקסט מוגדל: בהגדלה 2.0 תוכנו גבוה מ-1/1.2 מרוחבו.
                  childAspectRatio:
                      1.2 /
                      (MediaQuery.textScalerOf(context).scale(1) / 1.5).clamp(
                        1.0,
                        2.0,
                      ),
                ),
                // אריח "חדש" תמיד בסוף, גם כשהחיפוש לא מצא דבר.
                itemCount: workspaces.length + 1,
                // אריח לפי מזהה השולחן: כשהסינון משתנה, מצב העריכה של השם
                // עובר עם השולחן למקומו החדש, ולא נשאר באינדקס של שולחן אחר.
                findChildIndexCallback: (key) {
                  if (key is! ValueKey<String>) return null;
                  final index = workspaces.indexWhere(
                    (w) => w.id == key.value,
                  );
                  return index < 0 ? null : index;
                },
                itemBuilder: (context, index) {
                  if (index == workspaces.length) {
                    // "New Workspace" tile
                    return _buildNewWorkspaceTile(context);
                  } else {
                    // Workspace tile
                    final workspace = workspaces[index];
                    final isActive = state.activeWorkspaceId == workspace.id;
                    return _buildWorkspaceTile(
                      context,
                      workspace,
                      state.tabsOf(workspace, liveTabs),
                      isActive,
                      focusNode: index == 0 ? _firstTileFocus : null,
                    );
                  }
                },
              );
            },
          );
          // שדה החיפוש תמיד, כמו בתוספים, בהגדרות ובהיסטוריה (#2841).
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _buildSearchField(),
              const SizedBox(height: AppTokens.spaceSM),
              if (workspaces.isEmpty)
                const OtzariaEmptyState(
                  isCompact: true,
                  icon: OtzariaIcons.search_24_regular,
                  title: 'לא נמצאו שולחנות עבודה',
                ),
              Expanded(child: grid),
            ],
          );
        },
      ),
    );
  }

  /// התצוגה הצפופה של החלונית: שורה לכל שולחן.
  Widget _buildCompactList(
    BuildContext context,
    WorkspaceState state,
    List<Workspace> workspaces,
    List<OpenedTab> liveTabs,
  ) {
    final shrink = DialogPanelScope.isShrinkToContent(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(
            AppTokens.spaceSMD,
            AppTokens.spaceXS,
            AppTokens.spaceSMD,
            AppTokens.spaceXS,
          ),
          child: _buildSearchField(slim: true),
        ),
        Flexible(
          fit: shrink ? FlexFit.loose : FlexFit.tight,
          child: workspaces.isEmpty
              ? SizedBox(
                  height: shrink ? 140 : null,
                  child: const OtzariaEmptyState(
                    isCompact: true,
                    icon: OtzariaIcons.search_24_regular,
                    title: 'לא נמצאו שולחנות עבודה',
                  ),
                )
              : ListView.builder(
                  controller: _gridScroll,
                  shrinkWrap: shrink,
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppTokens.spaceXS,
                  ),
                  itemCount: workspaces.length,
                  itemBuilder: (context, index) {
                    final workspace = workspaces[index];
                    return _buildCompactWorkspace(
                      context,
                      workspace,
                      state.tabsOf(workspace, liveTabs),
                      state.activeWorkspaceId == workspace.id,
                      focusNode: index == 0 ? _firstTileFocus : null,
                    );
                  },
                ),
        ),
        const Divider(height: 1),
        Padding(
          padding: const EdgeInsets.all(AppTokens.spaceXS),
          child: CompactListRow(
            icon: const Icon(FluentIcons.add_24_regular),
            title: const Text('שולחן עבודה חדש'),
            onTap: () => _addWorkspace(context),
          ),
        ),
      ],
    );
  }

  Widget _buildCompactWorkspace(
    BuildContext context,
    Workspace workspace,
    List<OpenedTab> tabs,
    bool isActive, {
    FocusNode? focusNode,
  }) {
    final switching = context.read<WorkspaceBloc>().state.isChangingTabs;
    final count = tabs.length == 1 ? 'כרטיסייה אחת' : '${tabs.length} כרטיסיות';
    final titles = tabs.map((tab) => tab.title).join(', ');
    if (_renaming == workspace.id) {
      return Padding(
        key: ValueKey<String>(workspace.id),
        padding: const EdgeInsets.symmetric(horizontal: AppTokens.spaceSMD),
        child: _WorkspaceNameField(
          workspace: workspace,
          startInEditMode: true,
          onEditingDone: () => setState(() => _renaming = null),
          onDelete: null,
        ),
      );
    }
    return CompactListRow(
      key: ValueKey<String>(workspace.id),
      focusNode: focusNode,
      selected: isActive,
      icon: Icon(
        isActive
            ? OtzariaIcons.lectern_24_filled
            : OtzariaIcons.lectern_24_regular,
      ),
      title: Text(workspace.name),
      subtitle: tabs.isEmpty ? 'ריק' : '$count: $titles',
      subtitleTooltip: tabs.length > 1
          ? tabs.map((tab) => tab.title).join('\n')
          : null,
      onTap: () => _openWorkspace(context, workspace),
      actions: [
        if (isActive && workspace.isPinned)
          CompactRowAction(
            icon: FluentIcons.save_24_regular,
            tooltip: 'שמור את הספרים הפתוחים כעת בשולחן המקובע',
            onPressed: switching
                ? null
                : () => _saveSnapshot(context, workspace.id),
          ),
        CompactRowAction(
          icon: workspace.isPinned
              ? FluentIcons.pin_24_filled
              : FluentIcons.pin_24_regular,
          tooltip: workspace.isPinned
              ? 'בטל קיבוע'
              : 'קבע: בכל כניסה ייפתחו רק הספרים שנשמרו',
          selected: workspace.isPinned,
          onPressed: isActive && switching
              ? null
              : () => _togglePinned(context, workspace),
        ),
        CompactRowAction(
          icon: FluentIcons.edit_24_regular,
          tooltip: 'שנה שם',
          onPressed: () => setState(() => _renaming = workspace.id),
        ),
        CompactRowAction(
          icon: FluentIcons.delete_24_regular,
          tooltip: isActive
              ? NotesMessages.cannotDeleteActiveWorkspace
              : 'מחק שולחן עבודה',
          onPressed: isActive
              ? null
              : () => _deleteWorkspace(context, workspace),
        ),
      ],
    );
  }

  Widget _buildSearchField({bool? slim}) => OtzariaSearchField(
    slim: slim,
    controller: _search,
    focusNode: _searchFocus,
    // במגע, המקלדת הווירטואלית לא תיפתח מעצמה מעל האריחים.
    autofocus: !_isTouchPlatform,
    onSubmitted: (_) => _openFirstMatch(),
    hintText: 'חיפוש שולחן עבודה',
    onChanged: (value) => setState(() => _query = value),
    onClear: () => setState(() => _query = ''),
  );

  void _addWorkspace(BuildContext context) {
    final workspaceBloc = context.read<WorkspaceBloc>();
    workspaceBloc.add(
      AddWorkspace(
        name: uniqueWorkspaceName(workspaceBloc.state.workspaces),
        tabs: const [],
        currentTabIndex: 0,
      ),
    );
  }

  Widget _buildNewWorkspaceTile(BuildContext context) {
    return BlocBuilder<TabsBloc, TabsState>(
      builder: (context, tabsState) {
        return AppCard(
          margin: const EdgeInsets.all(4),
          onTap: () => _addWorkspace(context),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Container(
                width: _newTileIconBox,
                height: _newTileIconBox,
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.surfaceContainerHighest,
                  borderRadius: AppTokens.borderRadiusAll,
                ),
                child: Icon(
                  FluentIcons.add_24_regular,
                  size: AppTokens.iconXL,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 8),
              const Text(
                'שולחן עבודה חדש',
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildWorkspaceTile(
    BuildContext context,
    Workspace workspace,
    List<OpenedTab> tabs,
    bool isActive, {
    FocusNode? focusNode,
  }) {
    final cs = Theme.of(context).colorScheme;
    final switching = context.read<WorkspaceBloc>().state.isChangingTabs;
    // הפעיל: מסגרת הבחירה, ורק אזור התצוגה המקדימה בצבע "נבחר" (q9 שאלה 7).
    return AppCard(
      key: ValueKey<String>(workspace.id),
      margin: const EdgeInsets.all(4),
      active: isActive,
      focusNode: focusNode,
      onTap: () => _openWorkspace(context, workspace),
      child: Stack(
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Container(
                  width: double.infinity,
                  decoration: BoxDecoration(
                    color: isActive
                        ? AppSurfaces.selectedRow(cs)
                        : cs.surfaceContainerHighest,
                    borderRadius: AppTokens.borderRadiusAll,
                  ),
                  child: _buildWorkspacePreview(context, tabs, isActive),
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(8.0),
                child: _WorkspaceNameField(
                  workspace: workspace,
                  // הפעיל לא נמחק: הכפתור מושבת, במקום הודעת שגיאה.
                  onDelete: isActive
                      ? null
                      : () => _deleteWorkspace(context, workspace),
                ),
              ),
            ],
          ),
          PositionedDirectional(
            top: 4,
            end: 4,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (isActive && workspace.isPinned)
                  IconButton(
                    tooltip: 'שמור את הספרים הפתוחים כעת בשולחן המקובע',
                    icon: const Icon(
                      FluentIcons.save_24_regular,
                      size: AppTokens.iconSM,
                    ),
                    onPressed: switching
                        ? null
                        : () => _saveSnapshot(context, workspace.id),
                  ),
                IconButton(
                  tooltip: workspace.isPinned
                      ? 'בטל קיבוע'
                      : 'קבע: בכל כניסה ייפתחו רק הספרים שנשמרו',
                  isSelected: workspace.isPinned,
                  icon: const Icon(
                    FluentIcons.pin_24_regular,
                    size: AppTokens.iconSM,
                  ),
                  selectedIcon: const Icon(
                    FluentIcons.pin_24_filled,
                    size: AppTokens.iconSM,
                  ),
                  onPressed: isActive && switching
                      ? null
                      : () => _togglePinned(context, workspace),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _openWorkspace(
    BuildContext context,
    Workspace workspace,
  ) async {
    if (_switchPending) return;
    _switchPending = true;
    // הכרטיסיות נשמרות לשולחן, אך מצב ה-JS של תוסף אינו נשמר איתן.
    final tabsBloc = context.read<TabsBloc>();
    final workspaceBloc = context.read<WorkspaceBloc>();
    final sourceWorkspaceId = workspaceBloc.state.activeWorkspaceId;
    if (workspaceBloc.state.isChangingTabs) {
      _switchPending = false;
      return;
    }
    final navigationBloc = context.read<NavigationBloc>();
    final dismiss = DialogPanelScope.dismisserOf(context);
    final route = ModalRoute.of(context);
    if (!await confirmCloseTabs(context, tabsBloc.state.tabs)) {
      _switchPending = false;
      return;
    }
    if (!context.mounted ||
        route?.isCurrent != true ||
        workspaceBloc.state.isChangingTabs ||
        workspaceBloc.state.activeWorkspaceId != sourceWorkspaceId) {
      _switchPending = false;
      return;
    }
    workspaceBloc.add(
      SwitchToWorkspace(
        sourceWorkspaceId: sourceWorkspaceId,
        targetWorkspaceId: workspace.id,
        readCurrentTabs: () {
          final state = tabsBloc.state;
          return (
            tabs: state.tabs,
            activeTabIndex: state.currentTabIndex,
            activePane: state.activePaneSide,
          );
        },
        onCompleted: (hasTabs) {
          _switchPending = false;
          if (hasTabs == null || !context.mounted || route?.isCurrent != true) {
            return;
          }
          // גם שולחן ריק נפתח בעיון: מסך העיון הריק הוא הבית.
          navigationBloc.add(const NavigateToScreen(Screen.reading));
          dismiss();
        },
      ),
    );
  }

  Future<void> _deleteWorkspace(
    BuildContext context,
    Workspace workspace,
  ) async {
    final workspaceBloc = context.read<WorkspaceBloc>();
    final targetId = workspaceBloc.state.activeWorkspaceId;
    final route = ModalRoute.of(context);
    final summary = await workspaceBloc.summarizeDeletion(workspace);
    if (!context.mounted || route?.isCurrent != true || summary == null) return;
    final moved = targetId == null
        ? null
        : workspaceDeleteMoveText(summary.bookmarks, summary.groups);
    final confirmed = await showWarningDialog(
      context: context,
      title: 'למחוק את שולחן העבודה?',
      content: [
        'שולחן העבודה "${workspace.name}" והכרטיסיות שנשמרו בו יימחקו.',
        ?moved,
        if (summary.history > 0)
          'היסטוריית הקריאה שלו (${summary.history}) תימחק.',
      ].join('\n'),
      confirmText: 'מחק',
    );
    if (confirmed != true || workspaceBloc.isClosed) return;
    workspaceBloc.add(
      RemoveWorkspace(workspace.id, targetWorkspaceId: targetId),
    );
  }

  void _togglePinned(BuildContext context, Workspace workspace) {
    final bloc = context.read<WorkspaceBloc>();
    final windowKeys = AppWindowKeys.of(context);
    final isActive = bloc.state.activeWorkspaceId == workspace.id;
    if (isActive && bloc.state.isChangingTabs) return;
    final pin = !workspace.isPinned;
    // בקיבוע השולחן הפעיל, התמונה הקבועה היא מה שפתוח כעת ולא השמירה הקודמת.
    final tabsState = pin && isActive ? context.read<TabsBloc>().state : null;
    bloc.add(
      SetWorkspacePinned(
        workspaceId: workspace.id,
        isPinned: pin,
        tabsToSave: tabsState?.tabs,
        tabIndexToSave: tabsState?.currentTabIndex ?? 0,
        activePaneToSave: tabsState?.activePaneSide,
        onCompleted: (saved) {
          if (saved) {
            UiSnack.show(
              pin
                  ? NotesMessages.workspacePinned
                  : NotesMessages.workspaceUnpinned,
              window: windowKeys,
            );
          }
        },
      ),
    );
  }

  void _saveSnapshot(BuildContext context, String workspaceId) {
    final bloc = context.read<WorkspaceBloc>();
    final windowKeys = AppWindowKeys.of(context);
    if (bloc.state.isChangingTabs ||
        bloc.state.activeWorkspaceId != workspaceId) {
      return;
    }
    final tabsState = context.read<TabsBloc>().state;
    bloc.add(
      UpdateCurrentWorkspaceTabs(
        sourceWorkspaceId: workspaceId,
        tabs: tabsState.tabs,
        activeTabIndex: tabsState.currentTabIndex,
        activePane: tabsState.activePaneSide,
        onCompleted: (saved) {
          if (saved) {
            UiSnack.show(
              NotesMessages.workspaceSnapshotSaved,
              window: windowKeys,
            );
          }
        },
      ),
    );
  }

  Widget _buildWorkspacePreview(
    BuildContext context,
    List<OpenedTab> tabs,
    bool isActive,
  ) {
    final cs = Theme.of(context).colorScheme;
    final color = isActive ? AppSurfaces.onSelectedRow(cs) : cs.primary;
    final preview = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(OtzariaIcons.lectern_24_filled, size: 44, color: color),
        if (tabs.isNotEmpty) ...[
          const SizedBox(height: AppTokens.spaceXS),
          Text(
            tabs.length == 1 ? 'כרטיסייה אחת' : '${tabs.length} כרטיסיות',
            style: Theme.of(
              context,
            ).textTheme.bodySmall?.copyWith(color: color),
          ),
        ],
      ],
    );
    return Center(
      // שמות הכרטיסיות נשארים זמינים בריחוף, כמו שהיו בריבועים שהוחלפו.
      child: tabs.isEmpty
          ? preview
          : Tooltip(
              message: tabs.map((tab) => tab.title).join('\n'),
              child: preview,
            ),
    );
  }
}

/// מצב העריכה נשמר ב-State כדי שפתיחת המקלדת לא תסגור את שדה הקלט.
class _WorkspaceNameField extends StatefulWidget {
  const _WorkspaceNameField({
    required this.workspace,
    required this.onDelete,
    this.startInEditMode = false,
    this.onEditingDone,
  });

  final bool startInEditMode;
  final VoidCallback? onEditingDone;

  final Workspace workspace;

  /// null = מושבת (השולחן הפעיל).
  final VoidCallback? onDelete;

  @override
  State<_WorkspaceNameField> createState() => _WorkspaceNameFieldState();
}

class _WorkspaceNameFieldState extends State<_WorkspaceNameField> {
  final TextEditingController _controller = TextEditingController();
  bool _isEditing = false;

  @override
  void initState() {
    super.initState();
    if (widget.startInEditMode) _startEditing();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _startEditing() {
    final name = widget.workspace.name;
    // השם כולו מסומן, כך שהקלדה מחליפה אותו מיד (#6993).
    _controller.value = TextEditingValue(
      text: name,
      selection: TextSelection(baseOffset: 0, extentOffset: name.length),
    );
    _isEditing = true;
    if (mounted) setState(() {});
  }

  void _commitRenameAndClose() {
    final newName = _controller.text.trim();
    if (newName.isNotEmpty && newName != widget.workspace.name) {
      context.read<WorkspaceBloc>().add(
        RenameWorkspace(
          workspaceId: widget.workspace.id,
          newName: newName,
        ),
      );
    }
    setState(() => _isEditing = false);
    widget.onEditingDone?.call();
    // הפוקוס חוזר לכרטיס השולחן שמכיל את השדה, כך ש-Enter נוסף פותח אותו.
    Focus.maybeOf(context, createDependency: false)?.requestFocus();
  }

  static const _nameStyle = TextStyle(fontWeight: FontWeight.bold);

  @override
  Widget build(BuildContext context) {
    if (_isEditing) {
      return Row(
        children: [
          Expanded(
            child: RtlTextField(
              controller: _controller,
              autofocus: true,
              // כמו השם המוצג, כדי שהטקסט לא ישתנה בעריכה ואחריה (#7245).
              style: DefaultTextStyle.of(context).style.merge(_nameStyle),
              decoration: const InputDecoration(
                isDense: true,
              ),
              onSubmitted: (_) => _commitRenameAndClose(),
            ),
          ),
          const SizedBox(width: 6),
          AppIconButton(
            tooltip: 'שמור',
            icon: const Icon(FluentIcons.checkmark_24_regular),
            onPressed: _commitRenameAndClose,
          ),
        ],
      );
    }
    return Row(
      children: [
        Expanded(
          child: Text(
            widget.workspace.name,
            style: _nameStyle,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        AppIconButton(
          tooltip: 'שנה שם',
          icon: const Icon(FluentIcons.edit_24_regular),
          onPressed: _startEditing,
        ),
        AppIconButton(
          // המושבת (השולחן הפעיל) אומר למה (q10 שאלה 24).
          tooltip: widget.onDelete == null
              ? NotesMessages.cannotDeleteActiveWorkspace
              : 'מחק שולחן עבודה',
          icon: const Icon(FluentIcons.delete_24_regular),
          onPressed: widget.onDelete,
        ),
      ],
    );
  }
}
