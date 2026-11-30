import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/book_common/selection/selected_text_restore.dart';
import 'package:otzaria/core/windowing/app_window_keys.dart';
import 'package:otzaria/navigation/bloc/navigation_bloc.dart';
import 'package:otzaria/navigation/bloc/navigation_state.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/models/tab.dart';
import 'package:otzaria/theme/app_tokens.dart';
import 'package:otzaria/widgets/misc/app_menu_presentation.dart';
import 'package:otzaria/widgets/misc/escape_layers.dart';
import 'package:otzaria_context_menu/otzaria_context_menu.dart' as menu;

/// The text and source range belong to the same completed mouse selection.
/// Callbacks must not combine captured text with the reader's later indices.
@immutable
class ReaderSelectionSnapshot {
  const ReaderSelectionSnapshot({
    required this.text,
    required this.index,
    required this.lineStart,
    required this.lineEnd,
    required this.source,
    required this.startColumn,
  });

  final String text;
  final int index;
  final int lineStart;
  final int lineEnd;
  final SourceSelection? source;
  final int? startColumn;
}

/// Reuses the reader's existing icon row after a mouse selection finishes.
/// It observes pointer events without joining the selection/drag gesture arena.
class ReaderSelectionQuickActions extends StatefulWidget {
  const ReaderSelectionQuickActions({
    super.key,
    required this.selectionRevision,
    required this.sourceIdentity,
    required this.isSourceCurrent,
    required this.captureActions,
    required this.child,
    this.owner,
    this.enabled = true,
  });

  final ValueListenable<int> selectionRevision;
  final Object sourceIdentity;

  /// Checks live source state, including updates not yet painted by the reader.
  final bool Function() isSourceCurrent;
  final OpenedTab? owner;
  final bool enabled;
  final menu.AppContextMenuEntry? Function() captureActions;
  final Widget child;

  @override
  State<ReaderSelectionQuickActions> createState() =>
      _ReaderSelectionQuickActionsState();
}

class _ReaderSelectionQuickActionsState
    extends State<ReaderSelectionQuickActions>
    with WidgetsBindingObserver {
  final _menuKey = GlobalKey<menu.ContextMenuRegionState>();
  menu.AppContextMenuEntry? _entry;
  int? _pointer;
  int _revisionAtDown = 0;
  int _generation = 0;
  bool _released = false;
  bool _preferenceEnabled = false;
  bool _canShow = false;

  @override
  void initState() {
    super.initState();
    widget.selectionRevision.addListener(_selectionChanged);
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didUpdateWidget(ReaderSelectionQuickActions oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.selectionRevision != widget.selectionRevision) {
      oldWidget.selectionRevision.removeListener(_selectionChanged);
      widget.selectionRevision.addListener(_selectionChanged);
      _dismiss();
    }
    if (oldWidget.sourceIdentity != widget.sourceIdentity ||
        !identical(oldWidget.owner, widget.owner) ||
        (oldWidget.enabled && !widget.enabled)) {
      _dismiss();
    }
  }

  void _selectionChanged() {
    // A later change (for example Shift+Arrow before the next frame) no longer
    // belongs to the completed mouse gesture.
    if (_released) {
      _dismiss();
      return;
    }
    _menuKey.currentState?.closeMenu();
    if (_pointer == null) _generation++;
  }

  void _dismiss() {
    _generation++;
    _pointer = null;
    _released = false;
    _menuKey.currentState?.closeMenu();
  }

  void _down(PointerDownEvent event) {
    _dismiss();
    if (!widget.enabled ||
        !context.read<SettingsBloc>().state.selectionQuickActions ||
        event.kind != PointerDeviceKind.mouse ||
        event.buttons != kPrimaryMouseButton) {
      return;
    }
    _pointer = event.pointer;
    _revisionAtDown = widget.selectionRevision.value;
  }

  void _up(PointerUpEvent event) {
    if (_pointer != event.pointer) return;
    _released = true;
    final generation = _generation;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || generation != _generation) return;
      _pointer = null;
      _released = false;
      if (!_currentContextAllowsActions ||
          !widget.isSourceCurrent() ||
          !AppWindowKeys.isActiveWindow(context) ||
          widget.selectionRevision.value == _revisionAtDown) {
        return;
      }
      final captured = widget.captureActions();
      final actions = captured?.iconRowActions;
      if (actions == null || actions.isEmpty) return;
      final revision = widget.selectionRevision.value;
      final sourceIdentity = widget.sourceIdentity;
      _entry = menu.AppContextMenuEntry.iconRow([
        for (final action in actions)
          menu.AppContextMenuIconAction(
            icon: action.icon,
            label: action.label,
            tooltip: action.tooltip,
            enabled: action.enabled,
            onTap: () {
              if (mounted &&
                  _currentContextAllowsActions &&
                  widget.isSourceCurrent() &&
                  generation == _generation &&
                  revision == widget.selectionRevision.value &&
                  sourceIdentity == widget.sourceIdentity &&
                  AppWindowKeys.isActiveWindow(context)) {
                action.onTap?.call();
              }
            },
          ),
      ]);
      _menuKey.currentState?.openMenuAt(
        event.position + const Offset(0, AppTokens.spaceSM),
      );
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  bool _onScroll(ScrollNotification notification) {
    if (notification is ScrollStartNotification ||
        (notification is ScrollUpdateNotification &&
            notification.scrollDelta != 0)) {
      _menuKey.currentState?.closeMenu();
      // Autoscrolling during selection may finish with a useful range; a scroll
      // after release invalidates the pending position and the visible toolbar.
      if (_pointer == null || _released) _dismiss();
    }
    return false;
  }

  bool get _currentContextAllowsActions {
    if (!widget.enabled ||
        !context.read<SettingsBloc>().state.selectionQuickActions) {
      return false;
    }
    final screen = context.read<NavigationBloc?>()?.state.currentScreen;
    final tabs = context.read<TabsBloc?>();
    return (screen == null || screen == Screen.reading) &&
        (widget.owner == null ||
            tabs == null ||
            identical(tabs.state.activePane, widget.owner));
  }

  VoidCallback _registerEscape(OnKeyEventCallback handler) {
    KeyEventResult forWindow(KeyEvent event) =>
        mounted && _canShow && AppWindowKeys.isActiveWindow(context)
        ? handler(event)
        : KeyEventResult.ignored;
    EscapeLayers.add(forWindow);
    return () => EscapeLayers.remove(forWindow);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) _dismiss();
  }

  @override
  void dispose() {
    _generation++;
    widget.selectionRevision.removeListener(_selectionChanged);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _preferenceEnabled = context.select<SettingsBloc, bool>(
      (bloc) => bloc.state.selectionQuickActions,
    );
    final activePane = context.select<TabsBloc?, OpenedTab?>(
      (bloc) => bloc?.state.activePane,
    );
    final screen = context.select<NavigationBloc?, Screen?>(
      (bloc) => bloc?.state.currentScreen,
    );
    final canShow =
        widget.enabled &&
        _preferenceEnabled &&
        (screen == null || screen == Screen.reading) &&
        (widget.owner == null ||
            context.read<TabsBloc?>() == null ||
            identical(activePane, widget.owner));
    if (_canShow && !canShow) {
      _generation++;
      _pointer = null;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_canShow) _menuKey.currentState?.closeMenu();
      });
    }
    _canShow = canShow;
    return menu.ContextMenuRegion(
      key: _menuKey,
      manualOnly: true,
      consumeOutsidePointer: false,
      presentation: createAppMenuPresentation(context),
      registerEscape: _registerEscape,
      isActiveWindow: AppWindowKeys.isActiveWindow,
      onMenuClosed: () => _entry = null,
      menuBuilder: (_, _) => [?_entry],
      child: NotificationListener<ScrollNotification>(
        onNotification: _onScroll,
        child: Listener(
          onPointerDown: _down,
          onPointerUp: _up,
          onPointerCancel: (event) {
            if (_pointer == event.pointer) _dismiss();
          },
          child: widget.child,
        ),
      ),
    );
  }
}
