import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/find_ref/view/find_ref_panel.dart';
import 'package:otzaria/library/view/library_panel.dart';
import 'package:otzaria/navigation/side_panels/side_panels_controller.dart';
import 'package:otzaria/search/view/search_dialog.dart';
import 'package:otzaria/settings/l10n/chrome_directionality.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_state.dart';
import 'package:otzaria/tabs/models/combined_tab.dart';
import 'package:otzaria/tabs/models/searching_tab.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/tools/open_tool_tab.dart';
import 'package:otzaria/tools/tool_catalog_entry.dart';
import 'package:otzaria/tools/view/tools_launcher_panel.dart';
import 'package:otzaria/tour/tour_target_keys.dart';
import 'package:otzaria/widgets/layout/context_overlay_panel.dart';

/// מציג את החלונית הפתוחה ב-[SidePanelsController] מעל אזור התוכן.
class SidePanelHost extends StatefulWidget {
  const SidePanelHost({super.key, required this.controller});

  /// רוחב כל החלוניות; גרירה באחת נשמרת גם לאחרות.
  static const double width = 440;

  final SidePanelsController controller;

  @override
  State<SidePanelHost> createState() => _SidePanelHostState();
}

class _SidePanelHostState extends State<SidePanelHost> {
  /// נשארת אחרי הסגירה, כדי שהתוכן לא יתרוקן בזמן ההחלקה החוצה.
  SidePanel? _lastPanel;
  int _lastSession = 0;
  SearchPanelRequest _lastRequest = const SearchPanelRequest();

  SidePanelsController get _controller => widget.controller;

  Widget _buildContent(BuildContext context, SidePanel panel) {
    switch (panel) {
      case SidePanel.library:
        return const ContentDirectionality(child: LibraryPanel());
      case SidePanel.findRef:
        return const ContentDirectionality(child: FindRefPanel());
      case SidePanel.search:
        final request = _lastRequest;
        final target = request.editTab ?? request.existingTab;
        final content = ContentDirectionality(
          child: SearchDialog(
            existingTab: request.existingTab,
            editTab: request.editTab,
            initialSearchMode: request.initialSearchMode,
          ),
        );
        if (target == null) return content;
        // כרטיסייה שנסגרה שחררה את ה-bloc שלה, ואין מה לעדכן בה.
        return BlocListener<TabsBloc, TabsState>(
          listenWhen: (previous, state) =>
              _holdsTab(previous, target) && !_holdsTab(state, target),
          listener: (context, _) => SidePanelScope.maybeOf(context)?.close(),
          child: content,
        );
      case SidePanel.tools:
      case SidePanel.extensions:
        final isTools = panel == SidePanel.tools;
        return ToolsLauncherPanel(
          key: isTools
              ? TourTargetKeys.of(context).toolsLauncherPanel
              : const ValueKey('extensions-launcher'),
          section: isTools
              ? ToolsLauncherSection.tools
              : ToolsLauncherSection.extensions,
          onClose: _controller.close,
          onToolSelected: (entry) {
            _controller.close();
            openToolTab(this.context, entry);
          },
        );
    }
  }

  static bool _holdsTab(TabsState state, SearchingTab target) => state.tabs.any(
    (tab) =>
        identical(tab, target) ||
        tab is CombinedTab &&
            (identical(tab.rightTab, target) || identical(tab.leftTab, target)),
  );

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _controller,
    builder: (context, _) {
      if (_controller.panel case final panel?) {
        _lastPanel = panel;
        _lastSession = _controller.session;
        _lastRequest = _controller.searchRequest;
      }
      final panel = _lastPanel;
      return ContextOverlayPanel(
        isOpen: _controller.isOpen,
        onClose: _controller.close,
        onEscape: _controller.back,
        alignment: AlignmentDirectional.centerStart,
        width: SidePanelHost.width,
        minWidth: 300,
        contentPadding: EdgeInsets.zero,
        backgroundColor: AppSurfaces.cardDialogBackground(context),
        deferChildBuildOnOpen: true,
        fitContentHeight: panel == SidePanel.tools,
        child: panel == null
            ? const SizedBox.shrink()
            : KeyedSubtree(
                key: ValueKey(_lastSession),
                child: SidePanelScope(
                  controller: _controller,
                  session: _lastSession,
                  child: Builder(
                    builder: (context) => _buildContent(context, panel),
                  ),
                ),
              ),
      );
    },
  );
}
