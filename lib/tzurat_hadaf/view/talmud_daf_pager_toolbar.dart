part of 'talmud_daf_pager.dart';

extension _DafPagerToolbar on TalmudDafPagerState {
  Widget _toolbar() {
    final compact = AppDensity.of(context).isCompact;
    String t(String hebrew) => context.settingsText(hebrew);
    ActionButtonData action(
      IconData icon,
      String tip,
      VoidCallback? callback,
      ToolbarActionId id, {
      bool selected = false,
    }) => ActionButtonData.simple(
      icon: icon,
      tooltip: tip,
      onPressed: callback == null
          ? null
          : () {
              callback();
              _requestFocus();
            },
      compact: compact,
      actionId: id,
      selected: selected,
    );
    return FloatingPanel(
      child: ResponsiveActionBar(
        alwaysInMenu: const [],
        actions: [
          buildDafLayoutAction(
            context,
            layout: _mode,
            onSelected: (layout) {
              unawaited(_setMode(layout));
              _requestFocus();
            },
            spreadsAllowed: _spreadsAllowed,
          ),
          action(
            FluentIcons.zoom_out_24_regular,
            t('הקטנה'),
            () => _zoomAt(
              _transform.toScene(_viewport.center(Offset.zero)),
              1 / 1.2,
            ),
            ToolbarActionId.zoomOut,
          ),
          action(
            FluentIcons.zoom_in_24_regular,
            t('הגדלה'),
            () =>
                _zoomAt(_transform.toScene(_viewport.center(Offset.zero)), 1.2),
            ToolbarActionId.zoomIn,
          ),
          buildBookViewFitAction(
            nextIsPage:
                _geometry != null &&
                bookViewNextFitIsPage(
                  zoom: _scale,
                  widthZoom: _geometry!.fitWidth,
                ),
            onPressed: () => _fit(
              _geometry != null &&
                  bookViewNextFitIsPage(
                    zoom: _scale,
                    widthZoom: _geometry!.fitWidth,
                  ),
            ),
            compact: compact,
            translate: context.settingsText,
          ),
          if (widget.onPrint != null)
            ActionButtonData.split(
              icon: FluentIcons.print_24_regular,
              tooltip: t(DafToolbarLabels.print),
              onPressed: () => unawaited(_requestPrint(DafPrintKind.page)),
              compact: compact,
              actionId: ToolbarActionId.print,
              menuItems: [
                for (final kind in DafPrintKind.values)
                  action(
                    DafToolbarLabels.printIcon(kind),
                    t(DafToolbarLabels.printKind(kind)),
                    () => unawaited(_requestPrint(kind)),
                    ToolbarActionId.print,
                  ),
              ],
            ),
          if (selection.hasSelection)
            action(
              FluentIcons.copy_24_regular,
              t(DafToolbarLabels.copy),
              () => unawaited(_copy()),
              ToolbarActionId.copy,
            ),
        ],
      ),
    );
  }
}
