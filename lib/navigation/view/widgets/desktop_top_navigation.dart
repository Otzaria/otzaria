import 'dart:async';
import 'dart:math' as math;

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/theme/app_density.dart';
import 'package:otzaria/theme/app_tokens.dart';
import 'package:otzaria/widgets/controls/app_icon_button.dart';
import 'package:otzaria/widgets/misc/app_popup_menu.dart';

/// A destination in the optional desktop title-bar navigation.
class DesktopNavigationItem {
  const DesktopNavigationItem({
    required this.id,
    required this.label,
    required this.tooltip,
    required this.onPressed,
    this.icon,
    this.selectedIcon,
    this.imageAsset,
    this.selected = false,
  }) : assert(icon != null || imageAsset != null);

  final String id;
  final String label;
  final String tooltip;
  final VoidCallback onPressed;
  final IconData? icon;
  final IconData? selectedIcon;
  final String? imageAsset;
  final bool selected;

  Widget buildIcon() => imageAsset != null
      ? ImageIcon(AssetImage(imageAsset!))
      : Icon(selected ? selectedIcon ?? icon : icon);
}

/// Keeps the same destination order in the title bar and its overflow menu.
///
/// The title bar supplies a width budget that leaves room for its caption and
/// drag region. Each popup owns fresh target keys, so resizing or reopening a
/// menu cannot move a GlobalKey between an animating route and a visible button.
class DesktopTopNavigation extends StatefulWidget {
  const DesktopTopNavigation({super.key, required this.items});

  final List<DesktopNavigationItem> items;

  @override
  State<DesktopTopNavigation> createState() => DesktopTopNavigationState();
}

class DesktopTopNavigationState extends State<DesktopTopNavigation> {
  final _barKey = GlobalKey();
  final _overflowKey = GlobalKey();
  final _directKeys = <String, GlobalKey>{};
  List<DesktopNavigationItem> _overflowItems = const [];
  _NavigationMenuSession? _menu;
  int _tourRequest = 0;
  bool _closeScheduled = false;

  @override
  void didUpdateWidget(DesktopTopNavigation oldWidget) {
    super.didUpdateWidget(oldWidget);
    final ids = widget.items.map((item) => item.id).toSet();
    _directKeys.removeWhere((id, _) => !ids.contains(id));
    if (!listEquals(
      oldWidget.items.map(_menuIdentity).toList(),
      widget.items.map((item) => (item.id, item.label, item.selected)).toList(),
    )) {
      _scheduleMenuClose();
    }
  }

  static Object _menuIdentity(DesktopNavigationItem item) => (
    item.id,
    item.label,
    item.selected,
    item.icon,
    item.imageAsset,
  );

  /// Resolves the actual button or popup row. A hidden target falls back to the
  /// overflow trigger while its menu is still opening.
  Rect? targetRect(String id) {
    if (!widget.items.any((item) => item.id == id)) return null;
    return _rect(_directKeys[id]) ??
        _rect(_menu?.keys[id]) ??
        _rect(_overflowKey);
  }

  bool containsGlobalPosition(Offset position) =>
      _rect(_barKey)?.contains(position) ?? false;

  List<Rect> get targetRects {
    final menu = _menu;
    if (menu == null) {
      final rect = _rect(_barKey);
      return rect == null ? const [] : [rect];
    }
    return [
      if (_rect(_barKey) case final rect?) rect,
      for (final key in menu.keys.values)
        if (_rect(key) case final rect?) rect,
    ];
  }

  /// Reveals a hidden tour target only after its popup row has been mounted and
  /// the route's entrance animation has finished. A new step cancels the wait.
  Future<bool> revealForTour({String? itemId}) async {
    final request = ++_tourRequest;
    if (itemId != null && _rect(_directKeys[itemId]) != null) return true;
    if (_overflowItems.isEmpty) return itemId == null;
    if (itemId != null &&
        !_overflowItems.any((item) => item.id == itemId)) {
      return false;
    }
    final menu = _openMenu(forTour: true);
    if (menu == null || !await menu.ready.future) return false;
    if (!mounted ||
        request != _tourRequest ||
        !identical(menu, _menu) ||
        !menu.isCurrent) {
      return false;
    }
    final key = itemId == null ? menu.keys.values.first : menu.keys[itemId];
    final target = key?.currentContext;
    if (target == null || !target.mounted) return false;
    await Scrollable.ensureVisible(target, alignment: 0.5);
    await WidgetsBinding.instance.endOfFrame;
    return mounted &&
        request == _tourRequest &&
        identical(menu, _menu) &&
        menu.isCurrent &&
        _rect(key) != null;
  }

  void cancelTour() {
    _tourRequest++;
    if (_menu?.forTour == true) _closeMenu();
  }

  static Rect? _rect(GlobalKey? key) {
    final context = key?.currentContext;
    if (context == null || !context.mounted) return null;
    try {
      final object = context.findRenderObject();
      if (object is! RenderBox || !object.attached || !object.hasSize) {
        return null;
      }
      final rect = object.localToGlobal(Offset.zero) & object.size;
      return rect.isFinite && !rect.isEmpty ? rect.inflate(2) : null;
    } catch (_) {
      return null;
    }
  }

  void _scheduleMenuClose() {
    if (_menu == null || _closeScheduled) return;
    _closeScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _closeScheduled = false;
      if (mounted) _closeMenu();
    });
  }

  void _closeMenu() {
    _tourRequest++;
    final menu = _menu;
    _menu = null;
    menu?.cancel();
    if (mounted) setState(() {});
  }

  _NavigationMenuSession? _openMenu({bool forTour = false}) {
    if (_menu case final menu?) return menu;
    final anchor = _overflowKey.currentContext;
    if (anchor == null ||
        !anchor.mounted ||
        _overflowItems.isEmpty ||
        ModalRoute.of(context)?.isCurrent == false) {
      return null;
    }
    final items = List<DesktopNavigationItem>.of(_overflowItems);
    final menu = _NavigationMenuSession(items, forTour: forTour);
    setState(() => _menu = menu);
    final selected = items.where((item) => item.selected).firstOrNull?.id;
    final result = showAnchoredAppMenu<String>(
      context: context,
      anchorContext: anchor,
      initialValue: selected,
      itemsBuilder: (metrics) => [
        for (final item in items)
          buildAppPopupMenuItem<String>(
            context,
            AppMenuEntry(
              value: item.id,
              label: item.label,
              icon: item.imageAsset == null ? item.icon : null,
              labelWidget: _NavigationMenuTarget(
                onReady: (route) => menu.register(route),
                child: item.imageAsset == null
                    ? Text(item.label)
                    : Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          SizedBox(
                            width: metrics.iconSize,
                            height: metrics.iconSize,
                            child: item.buildIcon(),
                          ),
                          const SizedBox(width: AppTokens.spaceSM),
                          Flexible(child: Text(item.label)),
                        ],
                      ),
              ),
            ),
            metrics,
            selected,
            key: menu.keys[item.id],
          ),
      ],
    );
    unawaited(_finishMenu(menu, result));
    return menu;
  }

  Future<void> _finishMenu(
    _NavigationMenuSession menu,
    Future<String?> result,
  ) async {
    String? selected;
    var shouldActivate = false;
    try {
      selected = await result;
      shouldActivate = !menu.cancelled;
    } finally {
      menu.finish();
      if (mounted && identical(menu, _menu)) {
        setState(() => _menu = null);
      }
    }
    if (!mounted || !shouldActivate || selected == null) return;
    // Use the current destination and callback if pins or the screen changed
    // while the menu was open. A removed destination must not be activated.
    final item = widget.items.where((item) => item.id == selected).firstOrNull;
    item?.onPressed();
  }

  @override
  void dispose() {
    _tourRequest++;
    _menu?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final extent = AppIconButtonSize.small.extent(
      compact: AppDensity.of(context).isCompact,
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        final slots = constraints.maxWidth.isFinite
            ? math.max(1, (constraints.maxWidth / extent).floor())
            : widget.items.length;
        final visibleCount = slots >= widget.items.length
            ? widget.items.length
            : slots - 1;
        final overflow = widget.items.skip(visibleCount).toList();
        if (!listEquals(
          _overflowItems.map((item) => item.id).toList(),
          overflow.map((item) => item.id).toList(),
        )) {
          _scheduleMenuClose();
        }
        _overflowItems = overflow;
        return Row(
          key: _barKey,
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final item in widget.items.take(visibleCount))
              Semantics(
                selected: item.selected,
                child: AppIconButton(
                  key: _directKeys.putIfAbsent(item.id, GlobalKey.new),
                  tooltip: item.tooltip,
                  icon: item.buildIcon(),
                  size: AppIconButtonSize.small,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  isSelected: item.selected,
                  onPressed: item.onPressed,
                ),
              ),
            if (overflow.isNotEmpty)
              SizedBox(
                width: math.min(extent, constraints.maxWidth),
                child: AppIconButton(
                  key: _overflowKey,
                  tooltip: context.settingsText('יעדי ניווט נוספים'),
                  icon: const Icon(FluentIcons.more_horizontal_24_regular),
                  size: AppIconButtonSize.small,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  isSelected:
                      _menu != null || overflow.any((item) => item.selected),
                  onPressed: () => _openMenu(),
                ),
              ),
          ],
        );
      },
    );
  }
}

class _NavigationMenuSession {
  _NavigationMenuSession(
    List<DesktopNavigationItem> items, {
    required this.forTour,
  }) : keys = {for (final item in items) item.id: GlobalKey()};

  final Map<String, GlobalKey> keys;
  final bool forTour;
  final ready = Completer<bool>();
  ModalRoute<dynamic>? _route;
  AnimationStatusListener? _animationListener;
  bool cancelled = false;
  bool _closeScheduled = false;

  bool get isCurrent => _route?.isCurrent ?? false;

  void register(ModalRoute<dynamic>? route) {
    _route ??= route;
    if (cancelled) {
      _removeRoute();
      return;
    }
    final animation = _route?.animation;
    if (animation == null || animation.status == AnimationStatus.completed) {
      _completeIfMounted();
    } else if (_animationListener == null) {
      _animationListener = (status) {
        if (status == AnimationStatus.completed) _completeIfMounted();
      };
      animation.addStatusListener(_animationListener!);
    }
  }

  void _completeIfMounted() {
    if (ready.isCompleted || cancelled) return;
    if (!isCurrent) {
      cancel();
      return;
    }
    if (keys.values.every(
      (key) => DesktopTopNavigationState._rect(key) != null,
    )) {
      ready.complete(true);
      _detachListener();
    }
  }

  void _detachListener() {
    final listener = _animationListener;
    if (listener != null) _route?.animation?.removeStatusListener(listener);
    _animationListener = null;
  }

  void finish() {
    cancelled = true;
    _detachListener();
    if (!ready.isCompleted) ready.complete(false);
  }

  void cancel() {
    finish();
    _removeRoute();
  }

  void _removeRoute() {
    if (_closeScheduled) return;
    _closeScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _closeScheduled = false;
      final route = _route;
      final navigator = route?.navigator;
      if (navigator != null && navigator.mounted && route!.isActive) {
        navigator.removeRoute(route);
      }
    });
  }
}

class _NavigationMenuTarget extends StatefulWidget {
  const _NavigationMenuTarget({
    required this.onReady,
    required this.child,
  });

  final ValueChanged<ModalRoute<dynamic>?> onReady;
  final Widget child;

  @override
  State<_NavigationMenuTarget> createState() => _NavigationMenuTargetState();
}

class _NavigationMenuTargetState extends State<_NavigationMenuTarget> {
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.onReady(ModalRoute.of(context));
    });
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
