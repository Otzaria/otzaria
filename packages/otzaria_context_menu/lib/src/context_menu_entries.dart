part of 'context_menu_region.dart';

extension _ContextMenuEntries on ContextMenuRegionState {
  List<Widget> _buildMenuPanelChildren(
    BuildContext context,
    List<AppContextMenuEntry> entries,
    AppMenuMetrics metrics,
    double maxWidth,
    Map<AppContextMenuEntry, MenuController> submenuControllers,
    Map<AppContextMenuEntry, List<MenuController>> iconRowControllers,
  ) {
    final contentMaxWidth = maxWidth - metrics.itemPadding.horizontal;
    _keyboard.beginLevel('', entries.length);
    return entries.indexed.map<Widget>((indexed) {
      final (index, entry) = indexed;
      final id = '$index';
      if (entry.deferredEntry case final pending?) {
        final menuOverlay = _menuOverlayEntry;
        return NotificationListener<SizeChangedLayoutNotification>(
          onNotification: (_) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (!context.mounted || _menuOverlayEntry != menuOverlay) return;
              final overlay = Overlay.of(context, rootOverlay: true);
              final size = overlay.context.size;
              if (size != null) _repositionContextMenuWithinOverlay(size);
            });
            return true;
          },
          child: SizeChangedLayoutNotifier(
            child: FutureBuilder<AppContextMenuEntry?>(
              future: pending,
              builder: (context, snapshot) {
                final resolved = snapshot.data;
                if (resolved == null || _menuOverlayEntry != menuOverlay) {
                  return const SizedBox.shrink();
                }
                final key = widget.menuItemKeysByLabel?[resolved.label ?? ''];
                final submenu = _buildSubmenuEntry(
                  context,
                  resolved,
                  metrics,
                  key: key,
                  contentMaxWidth: contentMaxWidth,
                  submenuMaxWidth: maxWidth,
                  kbId: id,
                  submenuControllers: submenuControllers,
                  controllerKey: entry,
                );
                return _kbWrap(
                  id,
                  submenu ??
                      _buildLeafEntry(
                        context,
                        resolved,
                        metrics,
                        key: key,
                        contentMaxWidth: contentMaxWidth,
                        kbId: id,
                      ),
                );
              },
            ),
          ),
        );
      }
      if (entry.colorRowActions != null) {
        return _buildColorRow(entry.colorRowActions!, metrics, maxWidth, id);
      }
      if (entry.iconRowActions != null) {
        return _buildIconRow(
          context,
          entry.iconRowActions!,
          metrics,
          iconRowControllers[entry]!,
          id,
        );
      }

      if (entry.isDivider) {
        return SizedBox(
          height: metrics.dividerHeight,
          child: const Divider(height: 1),
        );
      }

      final submenu = _buildSubmenuEntry(
        context,
        entry,
        metrics,
        key: widget.menuItemKeysByLabel?[entry.label ?? ''],
        contentMaxWidth: contentMaxWidth,
        submenuMaxWidth: maxWidth,
        kbId: id,
        submenuControllers: submenuControllers,
      );
      if (submenu != null) return _kbWrap(id, submenu);

      if (entry.isHighlighted) {
        final press = entry.enabled
            ? () {
                _closeContextMenu();
                entry.onTap?.call();
              }
            : null;
        _keyboard.register(id, press == null ? null : _KbNode.action(press));
        return _kbWrap(
          id,
          _HoverableHighlightedRow(
            presentation: presentation,
            key: widget.menuItemKeysByLabel?[entry.label ?? ''],
            label: entry.label ?? '',
            icon: entry.icon,
            metrics: metrics,
            onTap: press,
          ),
        );
      }

      return _kbWrap(
        id,
        _buildLeafEntry(
          context,
          entry,
          metrics,
          key: widget.menuItemKeysByLabel?[entry.label ?? ''],
          contentMaxWidth: contentMaxWidth,
          kbId: id,
        ),
      );
    }).toList();
  }

  Widget _kbWrap(String id, Widget child) => _KbHighlight(
    keyboard: _keyboard,
    id: id,
    borderRadius: presentation.borderRadius,
    child: child,
  );

  Widget _buildColorRow(
    List<AppContextMenuColorAction> actions,
    AppMenuMetrics metrics,
    double maxWidth,
    String id,
  ) {
    final items = [
      for (final action in actions)
        action.onTap == null
            ? null
            : _KbNode.action(() {
                _closeContextMenu();
                action.onTap!.call();
              }),
    ];
    _keyboard.register(
      id,
      items.any((item) => item != null) ? _KbNode.row(items) : null,
    );
    return _AppContextMenuColorRow(
      actions: actions,
      metrics: metrics,
      maxWidth: maxWidth,
      closeMenu: _closeContextMenu,
      keyboard: _keyboard,
      rowId: id,
    );
  }

  Widget _buildIconRow(
    BuildContext context,
    List<AppContextMenuIconAction> actions,
    AppMenuMetrics metrics,
    List<MenuController> controllers,
    String id,
  ) {
    final items = <_KbNode?>[
      for (final (i, action) in actions.indexed)
        if (!action.enabled)
          null
        else if (action.submenuBuilder != null)
          _KbNode.submenu(
            controller: controllers[i],
            open: () => _keyboard.opener('$id#$i')?.call(),
          )
        else if (action.onTap != null)
          _KbNode.action(() {
            _closeContextMenu();
            action.onTap!.call();
          })
        else
          null,
    ];
    _keyboard.register(
      id,
      items.any((item) => item != null) ? _KbNode.row(items) : null,
    );
    return _AppContextMenuIconRow(
      presentation: presentation,
      actions: actions,
      metrics: metrics,
      menuStyle: _menuStyle(context),
      closeMenu: _closeContextMenu,
      submenuControllers: controllers,
      keyboard: _keyboard,
      rowId: id,
    );
  }

  List<AppContextMenuEntry> _normalizeEntries(
    List<AppContextMenuEntry> entries,
  ) {
    final result = <AppContextMenuEntry>[];
    for (final e in entries) {
      if (e.isDivider) {
        if (result.isEmpty || result.last.isDivider) continue;
        result.add(e);
      } else {
        result.add(e);
      }
    }
    while (result.isNotEmpty && result.last.isDivider) {
      result.removeLast();
    }
    return result;
  }

  List<Widget> _buildSubmenuChildren(
    BuildContext context,
    List<AppContextMenuEntry> entries,
    AppMenuMetrics metrics,
    double maxWidth,
    VoidCallback rebuildSubmenu,
    int depth,
    String kbLevel,
  ) {
    final submenuContentMaxWidth = maxWidth - metrics.itemPadding.horizontal;
    _keyboard.beginLevel(kbLevel, entries.length);
    if (_canWindowRows(entries)) {
      for (final (index, entry) in entries.indexed) {
        final press = _leafPress(entry, rebuildSubmenu);
        _keyboard.register(
          '$kbLevel/$index',
          press == null ? null : _KbNode.action(press),
        );
      }
      return [
        _WindowedMenuRows(
          entries: entries,
          metrics: metrics,
          keyboard: _keyboard,
          kbLevel: kbLevel,
          buildRow: (index) => entries[index].isDivider
              ? _submenuDivider
              : _kbWrap(
                  '$kbLevel/$index',
                  _buildLeafEntry(
                    context,
                    entries[index],
                    metrics,
                    key: entries[index].key,
                    contentMaxWidth: submenuContentMaxWidth,
                    kbId: '$kbLevel/$index',
                    rebuildSubmenu: rebuildSubmenu,
                  ),
                ),
          buildTemplate: (entry, label) => MenuItemButton(
            overflowAxis: Axis.vertical,
            style: buildAppSubmenuItemStyle(
              context,
              metrics,
              presentation: presentation,
            ),
            child: buildAppMenuRowContent(
              context,
              metrics,
              presentation: presentation,
              maxWidth: submenuContentMaxWidth,
              label: label,
              icon: entry.icon,
            ),
          ),
        ),
      ];
    }

    return entries.indexed.map((indexed) {
      final (index, entry) = indexed;
      final id = '$kbLevel/$index';
      if (entry.colorRowActions != null) {
        return _buildColorRow(entry.colorRowActions!, metrics, maxWidth, id);
      }
      if (entry.isDivider) return _submenuDivider;

      final submenu = _buildSubmenuEntry(
        context,
        entry,
        metrics,
        key: null,
        contentMaxWidth: submenuContentMaxWidth,
        submenuMaxWidth: submenuContentMaxWidth,
        kbId: id,
        depth: depth,
      );
      if (submenu != null) return _kbWrap(id, submenu);

      return _kbWrap(
        id,
        _buildLeafEntry(
          context,
          entry,
          metrics,
          key: entry.key,
          contentMaxWidth: submenuContentMaxWidth,
          kbId: id,
          rebuildSubmenu: rebuildSubmenu,
        ),
      );
    }).toList();
  }

  /// פריט עם תת-תפריט — עצל (childrenBuilder) או מוכן (children); null אם
  /// הפריט אינו תת-תפריט. משמש גם לתפריט הראשי וגם לתתי-התפריטים.
  Widget? _buildSubmenuEntry(
    BuildContext context,
    AppContextMenuEntry entry,
    AppMenuMetrics metrics, {
    required Key? key,
    required double contentMaxWidth,
    required double submenuMaxWidth,
    required String kbId,
    Map<AppContextMenuEntry, MenuController>? submenuControllers,
    AppContextMenuEntry? controllerKey,
    int depth = 0,
  }) {
    final childrenBuilder = entry.childrenBuilder;
    final rawChildren = entry.children;
    final List<AppContextMenuEntry> Function() entriesBuilder;
    var enabled = entry.enabled;
    if (childrenBuilder != null) {
      entriesBuilder = () => _normalizeEntries(childrenBuilder());
    } else if (rawChildren != null && rawChildren.isNotEmpty) {
      final normalizedChildren = _normalizeEntries(rawChildren);
      enabled &= hasEnabledAppContextMenuEntries(normalizedChildren);
      entriesBuilder = () => normalizedChildren;
    } else {
      return null;
    }

    if (!enabled) {
      _keyboard.register(kbId, null);
      return MenuItemButton(
        key: key,
        overflowAxis: Axis.vertical,
        requestFocusOnHover: false,
        style: buildAppSubmenuItemStyle(
          context,
          metrics,
          presentation: presentation,
        ),
        onPressed: null,
        child: buildAppMenuRowContent(
          context,
          metrics,
          presentation: presentation,
          maxWidth: contentMaxWidth,
          label: entry.label ?? '',
          labelWidget: entry.labelWidget,
          icon: entry.icon,
          trailing: entry.trailing,
          isDestructive: entry.isDestructive,
          enabled: false,
        ),
      );
    }

    final controller =
        submenuControllers?.putIfAbsent(
          controllerKey ?? entry,
          MenuController.new,
        ) ??
        MenuController();
    _submenuControllers[controller] = depth;
    // הרישום המדויק נעשה בבניית הכפתור; כאן רק כדי שהניווט ימצא את התחנה לפניה.
    _keyboard.register(
      kbId,
      _KbNode.submenu(
        controller: controller,
        open: () => _keyboard.opener(kbId)?.call(),
      ),
    );
    return _LazyAppSubmenuButton(
      presentation: presentation,
      key: key,
      keyboard: _keyboard,
      kbId: kbId,
      entry: entry,
      entriesBuilder: entriesBuilder,
      metrics: metrics,
      maxWidth: submenuMaxWidth,
      menuStyle: _menuStyle(context),
      controller: controller,
      onControllerUnmounted: () => _submenuControllers.remove(controller),
      onOpen: submenuControllers == null
          ? null
          : () {
              for (final ctrl in submenuControllers.values) {
                if (ctrl != controller && ctrl.isOpen) ctrl.close();
              }
            },
      onEmptySubmenuTap: entry.onEmptySubmenuTap == null
          ? null
          : () {
              _closeContextMenu();
              entry.onEmptySubmenuTap!.call();
            },
      buildChildren: (submenuEntries, submenuMaxWidth, rebuildSubmenu) =>
          _buildSubmenuChildren(
            context,
            submenuEntries,
            metrics,
            submenuMaxWidth,
            rebuildSubmenu,
            depth + 1,
            kbId,
          ),
    );
  }

  Widget _buildLeafEntry(
    BuildContext context,
    AppContextMenuEntry entry,
    AppMenuMetrics metrics, {
    required Key? key,
    required double contentMaxWidth,
    required String kbId,
    VoidCallback? rebuildSubmenu,
  }) {
    final keepOpen = entry.keepOpen && rebuildSubmenu != null;
    final press = _leafPress(entry, rebuildSubmenu);
    _keyboard.register(kbId, press == null ? null : _KbNode.action(press));
    return _wrapWithHoverPreview(
      entry,
      MenuItemButton(
        key: key,
        overflowAxis: Axis.vertical,
        requestFocusOnHover: false,
        closeOnActivate: !keepOpen,
        style: buildAppSubmenuItemStyle(
          context,
          metrics,
          presentation: presentation,
        ),
        onPressed: press,
        child: buildAppMenuRowContent(
          context,
          metrics,
          presentation: presentation,
          maxWidth: contentMaxWidth,
          label: entry.label ?? '',
          labelWidget: entry.labelWidget,
          icon: entry.icon,
          trailing: entry.trailing,
          isSelected: entry.isSelected,
          isDestructive: entry.isDestructive,
          enabled: entry.enabled,
        ),
      ),
    );
  }

  VoidCallback? _leafPress(
    AppContextMenuEntry entry,
    VoidCallback? rebuildSubmenu,
  ) => !entry.enabled
      ? null
      : entry.keepOpen && rebuildSubmenu != null
      ? () {
          entry.onTap?.call();
          rebuildSubmenu();
        }
      : () {
          _closeContextMenu();
          entry.onTap?.call();
        };

  Widget _wrapWithHoverPreview(AppContextMenuEntry entry, Widget child) {
    final previewBuilder = entry.hoverPreviewBuilder;
    final wrapper = widget.previewWrapper;
    if (previewBuilder == null || wrapper == null || !entry.enabled) {
      return child;
    }
    return wrapper(context, previewBuilder, _closeContextMenu, child);
  }
}
