import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/core/messages/notes_messages.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/core/windowing/app_window_keys.dart';
import 'package:otzaria/history/bloc/history_bloc.dart';
import 'package:otzaria/history/bloc/history_event.dart';
import 'package:otzaria/navigation/bloc/navigation_bloc.dart';
import 'package:otzaria/navigation/bloc/navigation_event.dart';
import 'package:otzaria/navigation/bloc/navigation_state.dart';
import 'package:otzaria/navigation/title_bar_flyout/title_bar_flyout_controller.dart';
import 'package:otzaria/navigation/title_bar_flyout/title_bar_flyout_header.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/models/tab.dart';
import 'package:otzaria/tabs/utils/confirm_close_tabs.dart';
import 'package:otzaria/theme/app_tokens.dart';
import 'package:otzaria/widgets/feedback/loading_indicator.dart';
import 'package:otzaria/widgets/feedback/otzaria_error_state.dart';
import 'package:otzaria/widgets/lists/compact_list_row.dart';
import 'package:otzaria/widgets/lists/compact_row_edit.dart';
import 'package:otzaria/widgets/lists/inline_confirm.dart';
import 'package:otzaria/widgets/lists/items_list_view.dart';
import 'package:otzaria/workspaces/bloc/workspace_bloc.dart';
import 'package:otzaria/workspaces/bloc/workspace_event.dart';
import 'package:otzaria/workspaces/bloc/workspace_state.dart';
import 'package:otzaria/workspaces/workspace.dart';
import 'package:otzaria/workspaces/workspace_delete_cleanup.dart';
import 'package:otzaria_icons/otzaria_icons.dart';

/// תוכן חלונית שולחנות העבודה שנפתחת מפס הכותרת.
class WorkspacesView extends StatefulWidget {
  const WorkspacesView({super.key});

  @override
  State<WorkspacesView> createState() => _WorkspacesViewState();
}

class _WorkspacesViewState extends State<WorkspacesView> {
  final _edit = CompactRowEdit();
  InlineConfirm? _confirm;
  bool _switchPending = false;

  /// המזהים שהיו לפני "שולחן עבודה חדש"; החדש שיתווסף אליהם נפתח לעריכת שם.
  Set<String>? _idsBeforeAdding;

  @override
  void initState() {
    super.initState();
    context.read<HistoryBloc?>()?.add(FlushHistory());
    context.read<WorkspaceBloc>().add(LoadWorkspaces());
  }

  @override
  void dispose() {
    _edit.dispose();
    super.dispose();
  }

  void _closeConfirm() {
    if (mounted) setState(() => _confirm = null);
  }

  void _addWorkspace() {
    final bloc = context.read<WorkspaceBloc>();
    final workspaces = bloc.state.workspaces;
    _idsBeforeAdding = {for (final w in workspaces) w.id};
    bloc.add(
      AddWorkspace(
        name: uniqueWorkspaceName(workspaces),
        tabs: const [],
        currentTabIndex: 0,
      ),
    );
  }

  void _editAddedWorkspace(WorkspaceState state) {
    final known = _idsBeforeAdding;
    if (known == null) return;
    final added = state.workspaces.where((w) => !known.contains(w.id));
    if (added.isEmpty) {
      if (state.error != null) _idsBeforeAdding = null;
      return;
    }
    _idsBeforeAdding = null;
    final workspace = added.first;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _edit.start(workspace.id, workspace.name);
    });
  }

  Future<void> _openWorkspace(
    Workspace workspace, {
    bool keepOpen = false,
  }) async {
    if (_switchPending) return;
    final tabsBloc = context.read<TabsBloc>();
    final workspaceBloc = context.read<WorkspaceBloc>();
    final navigationBloc = context.read<NavigationBloc>();
    final flyouts = TitleBarFlyoutController.of(context);
    final route = ModalRoute.of(context);
    final sourceWorkspaceId = workspaceBloc.state.activeWorkspaceId;
    if (workspaceBloc.state.isChangingTabs) return;
    _switchPending = true;
    // הכרטיסיות נשמרות לשולחן, אך מצב ה-JS של תוסף אינו נשמר איתן.
    if (!await confirmCloseTabs(context, tabsBloc.state.tabs) ||
        !mounted ||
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
          if (hasTabs == null) return;
          navigationBloc.add(const NavigateToScreen(Screen.reading));
          if (!keepOpen && mounted) flyouts.closeAfterOpening();
        },
      ),
    );
  }

  Future<void> _askDelete(Workspace workspace) async {
    final bloc = context.read<WorkspaceBloc>();
    final targetId = bloc.state.activeWorkspaceId;
    final summary = await bloc.summarizeDeletion(workspace);
    if (!mounted || summary == null) return;
    final moved = targetId == null
        ? null
        : workspaceDeleteMoveText(summary.bookmarks, summary.groups);
    setState(
      () => _confirm = InlineConfirm(
        key: ValueKey(workspace.id),
        title: 'למחוק את שולחן העבודה?',
        message: [
          'שולחן העבודה "${workspace.name}" והכרטיסיות שנשמרו בו יימחקו.',
          ?moved,
          if (summary.history > 0)
            'היסטוריית הקריאה שלו (${summary.history}) תימחק.',
        ].join('\n'),
        onCancel: _closeConfirm,
        onConfirm: () {
          bloc.add(RemoveWorkspace(workspace.id, targetWorkspaceId: targetId));
          _closeConfirm();
        },
      ),
    );
  }

  void _togglePinned(Workspace workspace) {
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
          if (!saved) return;
          UiSnack.show(
            pin
                ? NotesMessages.workspacePinned
                : NotesMessages.workspaceUnpinned,
            window: windowKeys,
          );
        },
      ),
    );
  }

  void _saveSnapshot(String workspaceId) {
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

  void _rename(Workspace workspace, String name) {
    if (name.isEmpty || name == workspace.name) return;
    context.read<WorkspaceBloc>().add(
      RenameWorkspace(workspaceId: workspace.id, newName: name),
    );
  }

  List<CompactRowAction> _actionsOf(
    BuildContext context,
    Workspace workspace,
    WorkspaceState state,
  ) {
    final isActive = state.activeWorkspaceId == workspace.id;
    final switching = isActive && state.isChangingTabs;
    return [
      if (isActive && workspace.isPinned)
        CompactRowAction(
          icon: FluentIcons.save_24_regular,
          tooltip: context.settingsText(
            'שמור את הספרים הפתוחים כעת בשולחן המקובע',
          ),
          onPressed: switching ? null : () => _saveSnapshot(workspace.id),
        ),
      CompactRowAction(
        icon: workspace.isPinned
            ? FluentIcons.pin_24_filled
            : FluentIcons.pin_24_regular,
        tooltip: context.settingsText(
          workspace.isPinned
              ? 'בטל קיבוע'
              : 'קבע: בכל כניסה ייפתחו רק הספרים שנשמרו',
        ),
        isSelected: workspace.isPinned,
        onPressed: switching ? null : () => _togglePinned(workspace),
      ),
      CompactRowAction(
        icon: FluentIcons.edit_24_regular,
        tooltip: context.settingsText('שנה שם'),
        onPressed: () => _edit.start(workspace.id, workspace.name),
      ),
      CompactRowAction(
        icon: FluentIcons.delete_24_regular,
        // הפעיל לא נמחק, והכפתור המושבת אומר למה.
        tooltip: isActive
            ? NotesMessages.cannotDeleteActiveWorkspace
            : context.settingsText('מחק שולחן עבודה'),
        isDestructive: true,
        onPressed: isActive ? null : () => _askDelete(workspace),
      ),
    ];
  }

  static String _tabsSummary(List<OpenedTab> tabs) => switch (tabs.length) {
    0 => 'ריק',
    1 => 'כרטיסייה אחת: ${tabs.single.title}',
    final count =>
      '$count כרטיסיות: ${tabs.map((tab) => tab.title).join(', ')}',
  };

  @override
  Widget build(BuildContext context) {
    final docked = TitleBarFlyoutScope.maybeOf(context)?.isDocked ?? false;
    return BlocConsumer<WorkspaceBloc, WorkspaceState>(
      listener: (_, state) => _editAddedWorkspace(state),
      builder: (context, state) => ListPanelBody(
        fill: docked,
        confirm: _confirm,
        header: TitleBarFlyoutHeader(
          title: context.settingsText('שולחנות עבודה'),
        ),
        child: _buildList(context, state, docked),
      ),
    );
  }

  Widget _buildList(BuildContext context, WorkspaceState state, bool docked) {
    // רענון של רשימה שכבר נטענה משאיר אותה על המסך.
    if (state.error != null || state.isLoading && state.workspaces.isEmpty) {
      final message = state.error == null
          ? const LoadingIndicator()
          : OtzariaErrorState(
              isCompact: true,
              title: 'לא ניתן לטעון את שולחנות העבודה',
              details: state.error,
            );
      return docked ? message : SizedBox(height: 200, child: message);
    }
    final liveTabs = context.select((TabsBloc bloc) => bloc.state.tabs);
    // הקו של החלונית (_FlyoutSurface) מצויר מעל הקצה הימני של הרשימה: בחלונית
    // צפה תמיד, ובעמודה נעוצה כשהממשק משמאל לימין (הקו בצד הסוף של הכרום).
    final edgeLine =
        TitleBarFlyoutScope.maybeOf(context) != null &&
        (!docked ||
            SettingsTextScope.languageOf(context).textDirection ==
                TextDirection.ltr);
    return ItemsListView(
      items: state.workspaces,
      shrinkWrap: !docked,
      hintText: 'חיפוש שולחן עבודה',
      emptyText: 'אין שולחנות עבודה',
      notFoundText: 'לא נמצאו שולחנות עבודה',
      titleBuilder: (item) => (item as Workspace).name,
      searchKeyBuilder: (item) => (item as Workspace).name,
      subtitleBuilder: (item) =>
          _tabsSummary(state.tabsOf(item as Workspace, liveTabs)),
      subtitleTooltipBuilder: (item) => state
          .tabsOf(item as Workspace, liveTabs)
          .map((tab) => tab.title)
          .join('\n'),
      trailingTextBuilder: (item) =>
          (item as Workspace).isPinned ? 'מקובע' : null,
      leadingIconBuilder: (item) => Icon(
        (item as Workspace).id == state.activeWorkspaceId
            ? OtzariaIcons.lectern_24_filled
            : OtzariaIcons.lectern_24_regular,
      ),
      isSelectedBuilder: (item) =>
          (item as Workspace).id == state.activeWorkspaceId,
      reorderEdgeLine: edgeLine,
      itemKeyBuilder: (item) => (item as Workspace).id,
      onReorder: (item, newIndex) {
        final id = (item as Workspace).id;
        final from = state.workspaces.indexWhere((w) => w.id == id);
        if (from == -1 || from == newIndex) return;
        context.read<WorkspaceBloc>().add(
          ReorderWorkspaces(
            workspaceId: id,
            targetWorkspaceId: state.workspaces[newIndex].id,
            insertAfter: from < newIndex,
          ),
        );
      },
      onItemTap: (_, item, _) => _openWorkspace(item as Workspace),
      onItemOpenInBackground: (_, item, _) =>
          _openWorkspace(item as Workspace, keepOpen: true),
      actionsBuilder: (context, item) =>
          _actionsOf(context, item as Workspace, state),
      edit: _edit,
      editKeyBuilder: (item) => (item as Workspace).id,
      editLabelBuilder: (_) => 'שם',
      onEditSubmitted: (item, text) => _rename(item as Workspace, text),
      footer: CompactListFooter(
        icon: FluentIcons.add_24_regular,
        text: context.settingsText('שולחן עבודה חדש'),
        onPressed: _addWorkspace,
        // בקו אחד עם האייקונים של השולחנות, שזזים פנימה בשביל הידית.
        startInset: state.workspaces.length < 2
            ? 0
            : ItemsListView.reorderGutter(edgeLine: edgeLine) -
                  AppTokens.spaceSM,
      ),
    );
  }
}
