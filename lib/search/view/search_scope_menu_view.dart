part of 'search_scope_menu.dart';

/// חלקי התצוגה של הרשימה: הכותרת, שביל הניווט, הרשימה, השורה והשורה התחתונה.
extension _ScopeMenuView on _SearchScopeMenuState {
  Widget _buildHeader(BuildContext context) {
    final theme = Theme.of(context);
    final title = _stack.isNotEmpty
        ? _stack.last.title
        : context.settingsText(switch (_view) {
            _View.base => 'ספרי יסוד',
            _ => 'כל הספרים',
          });
    return Padding(
      padding: const EdgeInsetsDirectional.only(
        start: AppTokens.spaceXS,
        end: AppTokens.spaceSM,
      ),
      child: Row(
        children: [
          AppIconButton(
            size: AppIconButtonSize.medium,
            icon: const Icon(FluentIcons.arrow_left_24_regular),
            tooltip: context.settingsText('חזרה'),
            onPressed: _goBack,
          ),
          Expanded(
            child: Semantics(
              header: true,
              child: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleSmall,
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// הדרך אל התיקייה הפתוחה; השם שלה עצמה כבר בכותרת.
  Widget _buildBreadcrumb(BuildContext context) {
    final trail = [
      context.settingsText(_view == _View.base ? 'ספרי יסוד' : 'כל הספרים'),
      for (final node in _stack.take(_stack.length - 1)) node.title,
    ];
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: AppTokens.spaceSM),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        reverse: true,
        child: Row(
          children: [
            for (var depth = 0; depth < trail.length; depth++) ...[
              if (depth > 0)
                Icon(
                  FluentIcons.chevron_right_16_regular,
                  size: AppTokens.iconXS,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ActionButton.inline(
                text: trail[depth],
                onPressed: () => _navigate(
                  () => _stack.removeRange(depth, _stack.length),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildList(BuildContext context) {
    if (_library == null || _isLoading) {
      return const Center(child: LoadingIndicator());
    }
    final groups = _groups();
    if (groups.isEmpty) {
      return OtzariaEmptyState(
        isCompact: true,
        icon: OtzariaIcons.search_in_library_24_regular,
        title: context.settingsText('לא נמצאו ספרים'),
      );
    }
    final items = <Widget Function(BuildContext)>[];
    var index = 0;
    for (final (groupIndex, group) in groups.indexed) {
      if (group.title case final title?) {
        items.add(
          (_) => Padding(
            padding: const EdgeInsets.only(
              top: AppTokens.spaceSM,
              bottom: AppTokens.spaceXS,
            ),
            child: SearchPanelHeading(title),
          ),
        );
      } else if (groupIndex > 0) {
        items.add(
          (context) => Divider(
            height: AppTokens.spaceSM,
            color: AppSurfaces.subtleDivider(Theme.of(context).colorScheme),
          ),
        );
      }
      for (final row in group.rows) {
        final itemIndex = index++;
        items.add((context) => _buildRow(context, row, itemIndex));
      }
    }
    return Listener(
      onPointerDown: _onPointer,
      onPointerHover: _onPointer,
      // לחיצה על שורה לא מוציאה את הפוקוס מהשדה, וההקלדה נמשכת.
      child: TextFieldTapRegion(
        child: ExcludeFocus(
          child: SuperListView.builder(
            controller: _scrollController,
            padding: const EdgeInsets.fromLTRB(
              AppTokens.spaceSM,
              0,
              AppTokens.spaceSM,
              AppTokens.spaceSM,
            ),
            itemCount: items.length,
            itemBuilder: (context, i) => items[i](context),
          ),
        ),
      ),
    );
  }

  void _onPointer(PointerEvent event) => _touchInput.value =
      event.kind != PointerDeviceKind.mouse &&
      event.kind != PointerDeviceKind.trackpad;

  Widget _buildRow(BuildContext context, _ScopeRow row, int index) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final highlighted = row.isEnabled && index == _highlight;
    final color = row.isEnabled ? cs.onSurface : theme.disabledColor;

    final label = MergeSemantics(
      child: InkWell(
        onTap: row.isEnabled ? row.activate : null,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            minHeight: SearchPanelRow.tapHeight(context),
          ),
          child: Padding(
            padding: const EdgeInsetsDirectional.only(
              start: AppTokens.spaceXS,
              end: AppTokens.spaceSM,
            ),
            child: Row(
              children: [
                SizedBox.square(
                  dimension: AppTokens.spaceXL,
                  child: row.onToggle == null
                      ? null
                      : Checkbox(
                          value: row.check,
                          tristate: true,
                          onChanged: (_) => row.activate(),
                        ),
                ),
                Icon(
                  row.icon,
                  size: AppTokens.iconMD,
                  color: !row.isEnabled
                      ? theme.disabledColor
                      : row.onOpen != null
                      ? cs.primary
                      : cs.onSurfaceVariant,
                ),
                const SizedBox(width: AppTokens.spaceSM),
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        row.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: color,
                        ),
                      ),
                      if (row.subtitle.isNotEmpty)
                        Text(
                          row.subtitle,
                          maxLines: row.isEnabled ? 1 : 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: row.isEnabled
                                ? cs.onSurfaceVariant
                                : theme.disabledColor,
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    return Builder(
      builder: (rowContext) {
        if (highlighted) _highlightContext = rowContext;
        return Material(
          color: highlighted ? AppSurfaces.focusedRow(cs) : Colors.transparent,
          clipBehavior: Clip.antiAlias,
          borderRadius: AppTokens.borderRadiusAll,
          child: MouseRegion(
            onEnter: (_) => _hoveredRow.value = index,
            onExit: (_) {
              if (_hoveredRow.value == index) _hoveredRow.value = -1;
            },
            child: DecoratedBox(
              position: DecorationPosition.foreground,
              decoration: highlighted
                  ? AppSurfaces.focusRingDecoration(cs)
                  : const BoxDecoration(),
              child: Row(
                children: [
                  Expanded(child: label),
                  if (row.onOnly case final onOnly?)
                    ListenableBuilder(
                      listenable: Listenable.merge([
                        _hoveredRow,
                        _touchInput,
                      ]),
                      builder: (context, button) =>
                          highlighted ||
                              _touchInput.value ||
                              _hoveredRow.value == index
                          ? button!
                          : const SizedBox.shrink(),
                      child: ActionButton.inline(
                        text: context.settingsText('רק'),
                        tooltip: context.settingsText('בחירה של זה בלבד'),
                        onPressed: onOnly,
                      ),
                    ),
                  if (row.onUpdate case final onUpdate?)
                    _rowButton(
                      FluentIcons.arrow_sync_24_regular,
                      context.settingsText('עדכן לפי הבחירה הנוכחית'),
                      onUpdate,
                    ),
                  if (row.onDelete case final onDelete?)
                    _rowButton(
                      FluentIcons.delete_24_regular,
                      context.settingsText('מחק היקף שמור'),
                      onDelete,
                    ),
                  if (row.onOpen case final onOpen?)
                    _rowButton(
                      FluentIcons.chevron_right_24_regular,
                      context.settingsText(
                        'פתיחת {name}',
                        args: {'name': row.label},
                      ),
                      onOpen,
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _rowButton(IconData icon, String tooltip, VoidCallback onPressed) =>
      AppIconButton(
        size: AppIconButtonSize.small,
        extent: SearchPanelRow.tapHeight(context),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        icon: Icon(icon),
        tooltip: tooltip,
        onPressed: onPressed,
      );

  Widget _buildFooter(BuildContext context) {
    final theme = Theme.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(
          top: BorderSide(
            color: theme.colorScheme.outlineVariant,
            width: AppTokens.borderThin,
          ),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: AppTokens.spaceSMD,
          vertical: AppTokens.spaceXS,
        ),
        child: Row(
          children: [
            Expanded(
              child: Semantics(
                liveRegion: true,
                child: Text(
                  searchScopeSummary(context, _selection, library: _library),
                  key: const ValueKey('search-scope-summary'),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            ),
            const SizedBox(width: AppTokens.spaceXS),
            // בשורש הפעולה היא שורה ברשימה; בסינון ובתוך תיקייה היא כאן.
            if (!_isEverything && (_hasActiveSearch || _view != _View.root))
              AppIconButton(
                key: const ValueKey('search-scope-save'),
                size: AppIconButtonSize.medium,
                icon: const Icon(FluentIcons.save_24_regular),
                tooltip: context.settingsText('שמור את הבחירה הנוכחית…'),
                onPressed: () => unawaited(_saveCurrentScope()),
              ),
            if (!_isEverything)
              ActionButton.ghost(
                key: const ValueKey('search-scope-clear'),
                text: context.settingsText('ניקוי'),
                onPressed: _clear,
              ),
          ],
        ),
      ),
    );
  }
}
