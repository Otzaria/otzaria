part of 'context_menu_region.dart';

class _AppContextMenuPanel extends StatelessWidget {
  final List<AppContextMenuEntry> entries;
  final AppMenuMetrics metrics;
  final MenuPresentation presentation;
  final MenuStyle? menuStyle;
  final double maxWidth;
  final double maxHeight;
  final List<Widget> Function(BuildContext, List<AppContextMenuEntry>)
  buildChildren;

  const _AppContextMenuPanel({
    required this.presentation,
    super.key,
    required this.entries,
    required this.metrics,
    required this.menuStyle,
    required this.maxWidth,
    required this.maxHeight,
    required this.buildChildren,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return FocusScope(
      skipTraversal: true,
      descendantsAreFocusable: false,
      child: Material(
        color:
            menuStyle?.backgroundColor?.resolve(const <WidgetState>{}) ??
            colorScheme.surfaceContainer,
        elevation:
            menuStyle?.elevation?.resolve(const <WidgetState>{})?.toDouble() ??
            AppMenuVisuals.panelElevation,
        shape:
            menuStyle?.shape?.resolve(const <WidgetState>{}) ??
            RoundedRectangleBorder(borderRadius: presentation.borderRadius),
        clipBehavior: Clip.antiAlias,
        child: IntrinsicWidth(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minWidth: metrics.menuMinWidth.clamp(0.0, maxWidth).toDouble(),
              maxWidth: maxWidth,
              maxHeight: maxHeight,
            ),
            child: SingleChildScrollView(
              padding: metrics.menuPadding,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: buildChildren(context, entries),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _HoverableHighlightedRow extends StatelessWidget {
  final String label;
  final IconData? icon;
  final VoidCallback? onTap;
  final AppMenuMetrics metrics;
  final MenuPresentation presentation;

  const _HoverableHighlightedRow({
    required this.presentation,
    super.key,
    required this.label,
    required this.icon,
    required this.onTap,
    required this.metrics,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final primary = colorScheme.primary;
    return Padding(
      padding: AppMenuVisuals.highlightedRowMargin,
      child: InkWell(
        onTap: onTap,
        borderRadius: presentation.borderRadius,
        child: Ink(
          height: metrics.itemHeight,
          padding: AppMenuVisuals.highlightedRowPadding,
          decoration: BoxDecoration(
            border: Border.all(color: primary, width: 1.5),
            borderRadius: presentation.borderRadius,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.max,
            children: [
              Text(
                label,
                style: TextStyle(
                  fontWeight: FontWeight.w600,
                  fontSize: metrics.fontSize,
                  color: primary,
                ),
              ),
              if (icon != null) ...[
                const Spacer(),
                const SizedBox(width: AppMenuVisuals.highlightedRowIconGap),
                Icon(icon, size: metrics.iconSize, color: primary),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _AppContextMenuColorRow extends StatelessWidget {
  final List<AppContextMenuColorAction> actions;
  final AppMenuMetrics metrics;
  final double maxWidth;
  final VoidCallback closeMenu;
  final _MenuKeyboard keyboard;
  final String rowId;

  const _AppContextMenuColorRow({
    required this.actions,
    required this.metrics,
    required this.maxWidth,
    required this.closeMenu,
    required this.keyboard,
    required this.rowId,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return ConstrainedBox(
      constraints: BoxConstraints(maxWidth: maxWidth),
      child: SizedBox(
        key: const ValueKey('context-color-row'),
        height: metrics.itemHeight,
        child: Center(
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final (i, action) in actions.indexed)
                  _KbHighlight(
                    keyboard: keyboard,
                    id: '$rowId#$i',
                    borderRadius: BorderRadius.circular(
                      AppMenuVisuals.swatchTapRadius,
                    ),
                    child: Tooltip(
                      message: action.label,
                      child: Semantics(
                        button: true,
                        enabled: action.onTap == null ? false : null,
                        selected: action.selected,
                        label: action.label,
                        child: InkWell(
                          key: ValueKey('context-color-${action.id}'),
                          onTap: action.onTap == null
                              ? null
                              : () {
                                  closeMenu();
                                  action.onTap!.call();
                                },
                          borderRadius: BorderRadius.circular(
                            AppMenuVisuals.swatchTapRadius,
                          ),
                          child: SizedBox.square(
                            dimension: 32,
                            child: Center(
                              child: Opacity(
                                opacity: action.onTap == null
                                    ? AppMenuVisuals.disabledSwatchOpacity
                                    : 1,
                                child: AnimatedContainer(
                                  duration: AppMenuVisuals.swatchAnimation,
                                  width: 20,
                                  height: 20,
                                  decoration: BoxDecoration(
                                    color: action.icon == null
                                        ? action.color
                                        : Colors.transparent,
                                    borderRadius: BorderRadius.circular(
                                      AppMenuVisuals.swatchRadius,
                                    ),
                                    border: Border.all(
                                      color: action.selected
                                          ? colorScheme.primary
                                          : colorScheme.outlineVariant,
                                      width: action.selected ? 3 : 1,
                                    ),
                                  ),
                                  child: action.icon == null
                                      ? null
                                      : Icon(
                                          action.icon,
                                          size: metrics.iconSize,
                                          color: colorScheme.onSurfaceVariant,
                                        ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _AppContextMenuIconRow extends StatelessWidget {
  final List<AppContextMenuIconAction> actions;
  final AppMenuMetrics metrics;
  final MenuPresentation presentation;
  final MenuStyle menuStyle;
  final VoidCallback closeMenu;
  final List<MenuController> submenuControllers;
  final _MenuKeyboard keyboard;
  final String rowId;

  const _AppContextMenuIconRow({
    required this.presentation,
    required this.actions,
    required this.metrics,
    required this.menuStyle,
    required this.closeMenu,
    required this.submenuControllers,
    required this.keyboard,
    required this.rowId,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
      // Center ממרכז את שורת האייקונים בלי להפוך את ה-Row ל-mainAxisSize.max
      // (max בתוך פאנל IntrinsicWidth שבר את הבחירה בעת פתיחת התפריט).
      child: Center(
        child: SingleChildScrollView(
          key: const ValueKey('context-icon-row-scroll'),
          scrollDirection: Axis.horizontal,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final (i, action) in actions.indexed)
                _IconRowButton(
                  presentation: presentation,
                  action: action,
                  metrics: metrics,
                  menuStyle: menuStyle,
                  closeMenu: closeMenu,
                  submenuController: submenuControllers[i],
                  rowControllers: submenuControllers,
                  keyboard: keyboard,
                  kbId: '$rowId#$i',
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _IconRowButton extends StatelessWidget {
  final AppContextMenuIconAction action;
  final AppMenuMetrics metrics;
  final MenuPresentation presentation;
  final MenuStyle menuStyle;
  final VoidCallback closeMenu;
  final MenuController submenuController;
  final List<MenuController> rowControllers;
  final _MenuKeyboard keyboard;
  final String kbId;

  const _IconRowButton({
    required this.presentation,
    required this.action,
    required this.metrics,
    required this.menuStyle,
    required this.closeMenu,
    required this.submenuController,
    required this.rowControllers,
    required this.keyboard,
    required this.kbId,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final hasSubmenu = action.submenuBuilder != null;
    final enabled = action.enabled && (action.onTap != null || hasSubmenu);
    final color = enabled
        ? colorScheme.onSurface
        : Theme.of(context).disabledColor;

    final content = Padding(
      padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 2),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          presentation.iconBuilder(
            context,
            action.icon,
            metrics.iconSize,
            color,
            false,
          ),
          const SizedBox(height: 2),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: Text(
                  action.label ?? action.tooltip ?? '',
                  style: TextStyle(
                    fontSize: AppMenuVisuals.iconRowLabelFontSize,
                    color: color,
                  ),
                  textAlign: TextAlign.center,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (hasSubmenu) presentation.downArrowBuilder(context, 12, color),
            ],
          ),
        ],
      ),
    );

    Widget button;
    if (hasSubmenu) {
      button = _IconRowSubmenu(
        presentation: presentation,
        action: action,
        metrics: metrics,
        menuStyle: menuStyle,
        closeMenu: closeMenu,
        controller: submenuController,
        rowControllers: rowControllers,
        enabled: enabled,
        keyboard: keyboard,
        kbId: kbId,
        // minWidth מאפשר גדילה עם textScaler; maxWidth מונע מ-label ארוך/טקסט
        // מוגדל מאוד להרחיב את הכפתורים מעבר לרוחב התפריט (הכיתוב נחתך במקום).
        child: ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 48, maxWidth: 96),
          child: content,
        ),
      );
    } else {
      button = InkWell(
        onTap: enabled
            ? () {
                closeMenu();
                action.onTap?.call();
              }
            : null,
        borderRadius: BorderRadius.circular(AppMenuVisuals.iconRowButtonRadius),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 48, maxWidth: 96),
          child: content,
        ),
      );
    }

    final tooltip = action.tooltip;
    if (tooltip != null && tooltip.isNotEmpty) {
      button = Tooltip(message: tooltip, child: button);
    }

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2),
      child: _KbHighlight(
        keyboard: keyboard,
        id: kbId,
        borderRadius: BorderRadius.circular(AppMenuVisuals.iconRowButtonRadius),
        child: button,
      ),
    );
  }
}

class _IconRowSubmenu extends StatefulWidget {
  final AppContextMenuIconAction action;
  final AppMenuMetrics metrics;
  final MenuPresentation presentation;
  final MenuStyle menuStyle;
  final VoidCallback closeMenu;
  final MenuController controller;
  final List<MenuController> rowControllers;
  final bool enabled;
  final Widget child;
  final _MenuKeyboard keyboard;
  final String kbId;

  const _IconRowSubmenu({
    required this.presentation,
    required this.action,
    required this.metrics,
    required this.menuStyle,
    required this.closeMenu,
    required this.controller,
    required this.rowControllers,
    required this.enabled,
    required this.child,
    required this.keyboard,
    required this.kbId,
  });

  @override
  State<_IconRowSubmenu> createState() => _IconRowSubmenuState();
}

class _IconRowSubmenuState extends State<_IconRowSubmenu> {
  // אותן השהיות כמו ב-AppSubmenuButton, כדי שכל התת-תפריטים ייפתחו וייסגרו אחד.
  static const _hoverOpenDelay = Duration(milliseconds: 500);
  static const _hoverCloseDelay = Duration(milliseconds: 400);
  List<AppContextMenuSubAction>? _entries;
  Timer? _hoverTimer;
  bool _overButton = false;
  bool _overPanel = false;
  bool _openedByHover = false;

  @override
  void initState() {
    super.initState();
    widget.keyboard.setOpener(widget.kbId, _openForKeyboard);
  }

  @override
  void dispose() {
    _hoverTimer?.cancel();
    widget.keyboard.clearOpener(widget.kbId, _openForKeyboard);
    super.dispose();
  }

  @override
  void didUpdateWidget(_IconRowSubmenu oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.action != widget.action ||
        oldWidget.controller != widget.controller) {
      _entries = oldWidget.controller.isOpen
          ? widget.action.submenuBuilder!()
          : null;
      _registerKeyboardLevel();
    }
  }

  void _registerKeyboardLevel() {
    final entries = _entries ?? const <AppContextMenuSubAction>[];
    widget.keyboard.beginLevel(widget.kbId, entries.length);
    for (final (i, entry) in entries.indexed) {
      widget.keyboard.register(
        '${widget.kbId}/$i',
        entry.enabled ? _KbNode.action(() => _activate(entry)) : null,
      );
    }
  }

  void _activate(AppContextMenuSubAction entry) {
    widget.closeMenu();
    entry.onTap?.call();
  }

  void _open({bool byHover = false}) {
    // Direct links and other submenu entries can perform work. Build them
    // when requested, not once for every context-menu opening.
    final entries = widget.action.submenuBuilder!();
    _openedByHover = byHover;
    for (final other in widget.rowControllers) {
      if (other != widget.controller && other.isOpen) other.close();
    }
    setState(() => _entries = entries);
    _registerKeyboardLevel();
    widget.controller.open();
  }

  void _openForKeyboard() {
    if (widget.enabled && !widget.controller.isOpen) _open();
  }

  // פתיחה בריחוף אחרי השהיה, וסגירה כשהעכבר יוצא מהכפתור ומהתת-תפריט.
  // תת-תפריט שנפתח בלחיצה או במקלדת נשאר פתוח עד סגירה מפורשת.
  void _setHover({bool? button, bool? panel}) {
    _overButton = button ?? _overButton;
    _overPanel = panel ?? _overPanel;
    _hoverTimer?.cancel();
    _hoverTimer = null;
    if (_overButton) {
      if (!widget.enabled || widget.controller.isOpen) return;
      _hoverTimer = Timer(_hoverOpenDelay, () {
        if (mounted && !widget.controller.isOpen) _open(byHover: true);
      });
    } else if (!_overPanel && _openedByHover && widget.controller.isOpen) {
      _hoverTimer = Timer(_hoverCloseDelay, widget.controller.close);
    }
  }

  void _toggle() {
    if (widget.controller.isOpen) {
      widget.controller.close();
      return;
    }
    _open();
  }

  @override
  Widget build(BuildContext context) {
    return MenuAnchor(
      controller: widget.controller,
      style: widget.menuStyle,
      menuChildren: [
        for (final (i, entry)
            in (_entries ?? const <AppContextMenuSubAction>[]).indexed)
          MouseRegion(
            onEnter: (_) => _setHover(panel: true),
            onExit: (_) => _setHover(panel: false),
            child: _KbHighlight(
              keyboard: widget.keyboard,
              id: '${widget.kbId}/$i',
              borderRadius: widget.presentation.borderRadius,
              child: MenuItemButton(
                requestFocusOnHover: false,
                style: buildAppSubmenuItemStyle(
                  context,
                  widget.metrics,
                  presentation: widget.presentation,
                ),
                onPressed: entry.enabled ? () => _activate(entry) : null,
                child: buildAppMenuRowContent(
                  context,
                  widget.metrics,
                  presentation: widget.presentation,
                  label: entry.label,
                  icon: entry.icon,
                  enabled: entry.enabled,
                ),
              ),
            ),
          ),
      ],
      builder: (context, controller, _) => MouseRegion(
        onEnter: (_) => _setHover(button: true),
        onExit: (_) => _setHover(button: false),
        child: InkWell(
          onTap: widget.enabled ? _toggle : null,
          borderRadius: BorderRadius.circular(
            AppMenuVisuals.iconRowButtonRadius,
          ),
          child: widget.child,
        ),
      ),
    );
  }
}
