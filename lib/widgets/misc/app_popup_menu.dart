import 'dart:async';
import 'dart:math';
import 'dart:ui' show SemanticsRole;

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:otzaria_icons/otzaria_icons.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria_context_menu/otzaria_context_menu.dart' as menu;
import 'package:otzaria_context_menu/otzaria_context_menu.dart'
    show AppMenuEntry;
import 'package:otzaria/widgets/misc/app_menu_items.dart';
import 'package:otzaria/widgets/text/rtl_text_field.dart';
import 'package:otzaria/widgets/widgets_exports.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';

export 'package:otzaria_context_menu/otzaria_context_menu.dart'
    show
        AppMenuEntry,
        AppContextMenuEntry,
        AppContextMenuIconAction,
        AppContextMenuColorAction,
        AppContextMenuSubAction,
        hasEnabledAppContextMenuEntries,
        calculateAppMenuLabelMaxWidth,
        calculateAppMenuPreferredWidth,
        calculateAppMenuPreferredWidthAsync;
export 'package:otzaria/widgets/misc/app_menu_items.dart'
    show
        buildAppMenuRowContent,
        buildAppPopupMenuItem,
        buildAppCustomPopupMenuItem,
        AppMenuRowEntry,
        buildAppSubmenuItemStyle,
        buildAppSubmenuPopupMenuItem;

part 'anchored_app_menu.dart';

/// מאפשר לתצוגה מקדימה יקרה לדחות פריסה מחוץ לתחום הציור של התפריט.
class AppMenuItemVisibility extends InheritedWidget {
  final bool isVisible;

  const AppMenuItemVisibility({
    super.key,
    required this.isVisible,
    required super.child,
  });

  static bool isVisibleOf(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<AppMenuItemVisibility>()
          ?.isVisible ??
      true;

  @override
  bool updateShouldNotify(AppMenuItemVisibility oldWidget) =>
      isVisible != oldWidget.isVisible;
}

class AppPopupMenuButton<T> extends StatefulWidget {
  final List<AppMenuEntry<T>>? entries;
  final List<PopupMenuEntry<T>> Function(BuildContext context)? itemBuilder;
  final ValueChanged<T>? onSelected;
  final Widget? child;
  final Widget? icon;
  final String? tooltip;
  final EdgeInsetsGeometry? padding;
  final BoxConstraints? constraints;
  final PopupMenuPosition position;
  final Offset offset;
  final bool enabled;
  final T? initialValue;
  final bool scrollToInitialValue;

  /// כשמוגדר, הכפתור יוצג כ-BarButton.icon (סרגל) במקום IconButton.
  /// הערך [icon] (Widget) ישמש כ-iconWidget ב-BarButton.icon.
  final IconData? iconData;

  /// כשמוגדר, הכפתור יוצג עם רקע טוני קבוע (secondaryContainer),
  /// ובריחוף יוצג צבע מוגבר — שימושי לכפתורי מצב פעיל (כמו מיון).
  final bool highlighted;

  /// נקרא כשהתפריט נפתח (בעכבר, במגע או במקלדת).
  final VoidCallback? onMenuOpened;

  /// נקרא גם בבחירה וגם בביטול, ומאפשר למארח להחזיר את הפוקוס לרכיב הפותח.
  final VoidCallback? onMenuClosed;

  const AppPopupMenuButton({
    super.key,
    this.entries,
    this.itemBuilder,
    this.onSelected,
    this.child,
    this.icon,
    this.tooltip,
    this.padding,
    this.constraints,
    this.position = PopupMenuPosition.under,
    this.offset = const Offset(0, 4),
    this.enabled = true,
    this.initialValue,
    this.scrollToInitialValue = false,
    this.iconData,
    this.highlighted = false,
    this.onMenuOpened,
    this.onMenuClosed,
  });

  @override
  State<AppPopupMenuButton<T>> createState() => _AppPopupMenuButtonState<T>();
}

class _AppPopupMenuButtonState<T> extends State<AppPopupMenuButton<T>> {
  final GlobalKey _anchorKey = GlobalKey();
  bool _isMenuOpen = false;

  bool get _isTouchMode {
    return switch (defaultTargetPlatform) {
      TargetPlatform.android || TargetPlatform.iOS => true,
      _ => false,
    };
  }

  /// צלע הכפתור לפי האילוצים שהמארח קבע, או null כשאין בהם מידה סופית.
  static double? _sideOf(BoxConstraints constraints) {
    final side = constraints.minWidth > 0
        ? constraints.minWidth
        : constraints.maxWidth;
    return side.isFinite && side > 0 ? side : null;
  }

  bool get _hasCompactConstraints {
    final constraints = widget.constraints;
    if (constraints == null) return false;
    final minWidth = constraints.minWidth;
    final maxWidth = constraints.maxWidth;
    final minHeight = constraints.minHeight;
    final maxHeight = constraints.maxHeight;
    final width = minWidth > 0 ? minWidth : maxWidth;
    final height = minHeight > 0 ? minHeight : maxHeight;
    return width > 0 && width <= 40 && height > 0 && height <= 40;
  }

  List<PopupMenuEntry<T>> _buildItems(
    BuildContext context,
    AppMenuMetrics metrics,
  ) {
    return widget.itemBuilder?.call(context) ??
        widget.entries!
            .map<PopupMenuEntry<T>>(
              (entry) => buildAppPopupMenuItem<T>(
                context,
                entry,
                metrics,
                widget.initialValue,
              ),
            )
            .toList();
  }

  Future<void> _showAdaptiveMenu() async {
    if (!widget.enabled) return;
    final anchorContext = _anchorKey.currentContext;
    if (anchorContext == null) return;

    setState(() => _isMenuOpen = true);
    widget.onMenuOpened?.call();
    final selected = await showAnchoredAppMenu<T>(
      context: context,
      anchorContext: anchorContext,
      itemsBuilder: (metrics) => _buildItems(context, metrics),
      position: widget.position,
      offset: widget.offset,
      initialValue: widget.scrollToInitialValue ? widget.initialValue : null,
    );
    if (mounted) setState(() => _isMenuOpen = false);
    widget.onMenuClosed?.call();

    if (selected != null) {
      widget.onSelected?.call(selected);
    }
  }

  Future<void> showMenu() => _showAdaptiveMenu();

  @override
  Widget build(BuildContext context) {
    assert(widget.entries != null || widget.itemBuilder != null);

    Widget trigger;
    if (widget.child != null) {
      trigger = InkWell(
        onTap: widget.enabled ? _showAdaptiveMenu : null,
        borderRadius: AppTokens.borderRadiusAll,
        child: widget.child,
      );
    } else if (widget.iconData != null) {
      // מצב Toolbar: BarButton.icon עם אייקון מסוגנן. חייב לגבור על מצב מגע —
      // כפתור טקסט רחב מפוצץ את תקציב הרוחב של הסרגל וגורם overflow (#891).
      final isCompact = AppDensity.of(context).isCompact;
      trigger = Opacity(
        opacity: widget.enabled ? 1.0 : 0.38,
        child: IgnorePointer(
          ignoring: !widget.enabled,
          child: BarButton.icon(
            tooltip: widget.tooltip ?? '',
            icon: widget.iconData!,
            iconWidget: widget.icon,
            compact: isCompact,
            selected: _isMenuOpen,
            onPressed: _showAdaptiveMenu,
          ),
        ),
      );
    } else if (_isTouchMode &&
        widget.tooltip != null &&
        !_hasCompactConstraints) {
      trigger = ActionButton.ghost(
        onPressed: widget.enabled ? _showAdaptiveMenu : null,
        iconWidget:
            widget.icon ?? const Icon(FluentIcons.more_vertical_24_regular),
        text: widget.tooltip!,
      );
    } else if (widget.highlighted) {
      final constraints = widget.constraints;
      trigger = AppIconButton(
        onPressed: widget.enabled ? _showAdaptiveMenu : null,
        tooltip: widget.tooltip ?? '',
        extent: constraints == null ? null : _sideOf(constraints),
        fill: AppIconButtonFill.tonal,
        icon: widget.icon ?? const Icon(FluentIcons.more_vertical_24_regular),
      );
    } else {
      trigger = IconButton(
        onPressed: widget.enabled ? _showAdaptiveMenu : null,
        padding: widget.padding ?? EdgeInsets.zero,
        constraints: widget.constraints,
        tooltip: widget.tooltip,
        icon: widget.icon ?? const Icon(FluentIcons.more_vertical_24_regular),
      );
    }

    if (widget.child == null &&
        widget.constraints != null &&
        trigger is! IconButton) {
      trigger = ConstrainedBox(
        constraints: widget.constraints!,
        child: Center(child: trigger),
      );
    }

    return KeyedSubtree(
      key: _anchorKey,
      child: trigger,
    );
  }
}

final _anchoredMenusByOwner = <ModalRoute<dynamic>, Set<PopupRoute<dynamic>>>{};

Future<T?> _pushAnchoredMenu<T>(
  NavigatorState navigator,
  ModalRoute<dynamic>? owner,
  PopupRoute<T> menu,
) async {
  if (owner == null) return navigator.push(menu);
  final menus = _anchoredMenusByOwner.putIfAbsent(owner, () => {});
  menus.add(menu);
  try {
    return await navigator.push(menu);
  } finally {
    menus.remove(menu);
    if (menus.isEmpty) _anchoredMenusByOwner.remove(owner);
  }
}

/// מסיר רק את התפריטים שנפתחו מתוך [owner], גם כשהם מכוסים בנתיב אחר.
void dismissAnchoredAppMenus(ModalRoute<dynamic> owner) {
  final menus = _anchoredMenusByOwner[owner];
  if (menus == null) return;
  for (final menu in menus.toList()) {
    if (menu.isActive) menu.navigator?.removeRoute(menu);
  }
}

Future<T?> showAnchoredAppSearchMenu<T>({
  required BuildContext context,
  required BuildContext anchorContext,
  required List<AppMenuEntry<T>> entries,
  T? initialValue,
  String searchHint = 'חיפוש',
  bool trackItemVisibility = false,
  PopupMenuPosition position = PopupMenuPosition.under,
  Offset offset = const Offset(0, 4),
  List<String>? filterLabels,
  List<bool Function(AppMenuEntry<T>)?>? filterPredicates,
  int initialFilter = 0,
  double? menuMinWidth,
}) async {
  if (entries.isEmpty) return null;

  final metrics =
      Theme.of(context).extension<AppMenuMetrics>() ??
      AppMenuMetrics.create(compactMenus: false);

  final ownerRoute = ModalRoute.of(anchorContext);
  final overlay = Overlay.of(context).context.findRenderObject() as RenderBox;
  final preferredWidth = await menu.calculateAppMenuPreferredWidthAsync(
    metrics,
    entries,
    maxWidth: overlay.size.width,
    textScaler: MediaQuery.textScalerOf(context),
  );
  if (!context.mounted ||
      !anchorContext.mounted ||
      !overlay.attached ||
      ownerRoute?.isCurrent == false) {
    return null;
  }
  final renderBox = anchorContext.findRenderObject() as RenderBox;
  final targetRect = MatrixUtils.transformRect(
    renderBox.getTransformTo(overlay),
    Offset.zero & renderBox.size,
  );

  // גובה מקסימלי: שדה חיפוש + שורת סינון (אם יש) + עד 8 פריטים + ריפוד
  const double searchBarHeight = 56.0;
  const double filterRowHeight = 40.0;
  const int maxItemsVisible = 8;
  final hasFilters = filterLabels != null && filterLabels.isNotEmpty;
  final maxMenuHeight =
      searchBarHeight +
      (hasFilters ? filterRowHeight : 0.0) +
      (metrics.itemHeight * maxItemsVisible) +
      metrics.menuPadding.vertical +
      8;

  final spaceBelow = overlay.size.height - targetRect.bottom - offset.dy;
  final spaceAbove = targetRect.top - offset.dy;
  final preferBelow = position == PopupMenuPosition.under;
  final shouldOpenBelow = preferBelow
      ? (spaceBelow >= maxMenuHeight || spaceBelow >= spaceAbove)
      : !(spaceAbove >= maxMenuHeight || spaceAbove >= spaceBelow);

  final availableHeight = shouldOpenBelow ? spaceBelow : spaceAbove;
  // אל תחרוג ממה שזמין; קח את המינימום בין הזמין לבין הגובה המבוקש.
  // הרשימה הפנימית גלילה, אז גם תפריט נמוך נשאר שמיש.
  final menuHeight = min(availableHeight, maxMenuHeight);

  final menuTop = shouldOpenBelow
      ? targetRect.bottom + offset.dy
      : targetRect.top - menuHeight - offset.dy;

  // רוחב התוכן והטריגר מוגבל ל-overlay כדי שלא יגלוש מעבר לחלון.
  final filterRowWidth = hasFilters
      ? _calculateFilterRowWidth(
          metrics,
          filterLabels,
          MediaQuery.textScalerOf(context),
        )
      : 0.0;
  final effectiveWidth = [
    menuMinWidth ?? 0.0,
    preferredWidth,
    filterRowWidth,
    targetRect.width,
  ].reduce(max).clamp(0.0, overlay.size.width);
  // קצה ההתחלה של התפריט מיושר לקצה ההתחלה של הכפתור (לפי כיוון הפותח),
  // והתפריט מתרחב לכיוון הקריאה. בחריגה מהחלון — מיישרים לקצה הנגדי.
  final textDirection = Directionality.of(context);
  final isRtl = textDirection == TextDirection.rtl;
  final alignedLeft = isRtl
      ? targetRect.right - effectiveWidth
      : targetRect.left;
  final overflows = isRtl
      ? alignedLeft < 0
      : alignedLeft + effectiveWidth > overlay.size.width;
  final fallbackLeft = isRtl
      ? targetRect.left
      : targetRect.right - effectiveWidth;
  final maxLeft = max(0.0, overlay.size.width - effectiveWidth);
  final menuLeft = (overflows ? fallbackLeft : alignedLeft).clamp(0.0, maxLeft);

  return _pushAnchoredMenu(
    Navigator.of(context),
    ownerRoute,
    _AnchoredSearchMenuRoute<T>(
      anchorRect: Rect.fromLTWH(
        menuLeft,
        menuTop,
        effectiveWidth,
        menuHeight,
      ),
      entries: entries,
      initialValue: initialValue,
      searchHint: searchHint,
      trackItemVisibility: trackItemVisibility,
      metrics: metrics,
      textDirection: textDirection,
      filterLabels: filterLabels,
      filterPredicates: filterPredicates,
      initialFilter: initialFilter,
      transitionDuration: AppMotion.duration(
        context,
        const Duration(milliseconds: 100),
      ),
    ),
  );
}

class _AnchoredSearchMenuRoute<T> extends PopupRoute<T> {
  final Rect anchorRect;
  final List<AppMenuEntry<T>> entries;
  final T? initialValue;
  final String searchHint;
  final bool trackItemVisibility;
  final AppMenuMetrics metrics;
  final TextDirection textDirection;
  final List<String>? filterLabels;
  final List<bool Function(AppMenuEntry<T>)?>? filterPredicates;
  final int initialFilter;

  _AnchoredSearchMenuRoute({
    required this.anchorRect,
    required this.entries,
    required this.initialValue,
    required this.searchHint,
    required this.trackItemVisibility,
    required this.metrics,
    required this.textDirection,
    this.filterLabels,
    this.filterPredicates,
    this.initialFilter = 0,
    required this.transitionDuration,
  });

  @override
  Color? get barrierColor => null;

  @override
  bool get barrierDismissible => true;

  @override
  String? get barrierLabel => 'Dismiss';

  @override
  final Duration transitionDuration;

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) {
    // ה-route לא יורש את ה-Directionality של הפותח — משחזרים אותו כאן.
    return Directionality(
      textDirection: textDirection,
      child: _AnchoredSearchMenuContent<T>(
        anchorRect: anchorRect,
        entries: entries,
        initialValue: initialValue,
        searchHint: searchHint,
        trackItemVisibility: trackItemVisibility,
        metrics: metrics,
        animation: animation,
        filterLabels: filterLabels,
        filterPredicates: filterPredicates,
        initialFilter: initialFilter,
      ),
    );
  }
}

class _AnchoredSearchMenuContent<T> extends StatefulWidget {
  final Rect anchorRect;
  final List<AppMenuEntry<T>> entries;
  final T? initialValue;
  final String searchHint;
  final bool trackItemVisibility;
  final AppMenuMetrics metrics;
  final Animation<double> animation;
  final List<String>? filterLabels;
  final List<bool Function(AppMenuEntry<T>)?>? filterPredicates;
  final int initialFilter;

  const _AnchoredSearchMenuContent({
    required this.anchorRect,
    required this.entries,
    required this.initialValue,
    required this.searchHint,
    required this.trackItemVisibility,
    required this.metrics,
    required this.animation,
    this.filterLabels,
    this.filterPredicates,
    this.initialFilter = 0,
  });

  @override
  State<_AnchoredSearchMenuContent<T>> createState() =>
      _AnchoredSearchMenuContentState<T>();
}

class _AnchoredSearchMenuContentState<T>
    extends State<_AnchoredSearchMenuContent<T>> {
  late final TextEditingController _searchController;
  late final FocusNode _searchFocus;
  ScrollController? _scrollController;
  late final int _initialIndex;
  String _query = '';
  late int _activeFilter;

  @override
  void initState() {
    super.initState();
    final filterCount = widget.filterLabels?.length ?? 0;
    _activeFilter = filterCount == 0
        ? 0
        : widget.initialFilter.clamp(0, filterCount - 1);
    _searchController = TextEditingController();
    _searchFocus = FocusNode();
    _initialIndex = widget.initialValue == null
        ? 0
        : _filteredEntries.indexWhere((e) => e.value == widget.initialValue);
    _searchController.addListener(_onSearchChanged);

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _searchFocus.requestFocus();
    });
  }

  @override
  void dispose() {
    _searchController.removeListener(_onSearchChanged);
    _searchController.dispose();
    _searchFocus.dispose();
    _scrollController?.dispose();
    super.dispose();
  }

  void _onSearchChanged() {
    if (_query == _searchController.text) return;
    setState(() => _query = _searchController.text);
  }

  List<AppMenuEntry<T>> get _filteredEntries {
    var entries = widget.entries;

    final predicates = widget.filterPredicates;
    if (predicates != null &&
        _activeFilter < predicates.length &&
        predicates[_activeFilter] != null) {
      final predicate = predicates[_activeFilter]!;
      entries = entries.where(predicate).toList();
    }

    if (_query.isEmpty) return entries;
    final lowerQuery = _query.toLowerCase();
    return entries
        .where((e) => e.label.toLowerCase().contains(lowerQuery))
        .toList();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final filtered = _filteredEntries;
    final menuColor = Theme.of(context).popupMenuTheme.color ?? cs.surface;

    return Stack(
      children: [
        Positioned(
          left: widget.anchorRect.left,
          top: widget.anchorRect.top,
          width: widget.anchorRect.width,
          height: widget.anchorRect.height,
          child: FadeTransition(
            opacity: widget.animation,
            child: Material(
              elevation: AppTokens.elevation2,
              shadowColor: AppShadows.color(cs),
              shape: AppSurfaces.raisedShape(context),
              color: menuColor,
              clipBehavior: Clip.antiAlias,
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(8, 8, 8, 4),
                    child: RtlTextField(
                      controller: _searchController,
                      focusNode: _searchFocus,
                      style: TextStyle(
                        fontSize: widget.metrics.fontSize,
                        color: cs.onSurface,
                      ),
                      decoration: InputDecoration(
                        hintText: widget.searchHint,
                        hintStyle: TextStyle(
                          color: cs.onSurfaceVariant,
                          fontSize: widget.metrics.fontSize,
                        ),
                        isDense: true,
                        prefixIcon: Icon(
                          OtzariaIcons.search_24_regular,
                          size: widget.metrics.iconSize,
                          color: cs.onSurfaceVariant,
                        ),
                        filled: true,
                        fillColor: cs.onSurface.withValues(alpha: 0.06),
                        border: OutlineInputBorder(
                          borderRadius: AppTokens.borderRadiusAll,
                          borderSide: BorderSide.none,
                        ),
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 8,
                        ),
                      ),
                    ),
                  ),
                  if (widget.filterLabels != null &&
                      widget.filterLabels!.isNotEmpty) ...[
                    Padding(
                      padding: const EdgeInsets.fromLTRB(8, 0, 8, 4),
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: [
                            for (
                              int i = 0;
                              i < widget.filterLabels!.length;
                              i++
                            ) ...[
                              if (i > 0) const SizedBox(width: 6),
                              FilterChip(
                                label: Text(
                                  widget.filterLabels![i],
                                  style: TextStyle(
                                    fontSize: widget.metrics.fontSize - 1,
                                  ),
                                ),
                                selected: _activeFilter == i,
                                onSelected: (_) {
                                  setState(() => _activeFilter = i);
                                  WidgetsBinding.instance.addPostFrameCallback((
                                    _,
                                  ) {
                                    if (mounted &&
                                        _scrollController?.hasClients == true) {
                                      _scrollController!.jumpTo(0);
                                    }
                                  });
                                },
                                materialTapTargetSize:
                                    MaterialTapTargetSize.shrinkWrap,
                                visualDensity: VisualDensity.compact,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 2,
                                ),
                                showCheckmark: false,
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ],
                  Expanded(
                    child: filtered.isEmpty
                        ? Center(
                            child: Text(
                              context.settingsText('אין תוצאות'),
                              style: TextStyle(
                                color: cs.onSurfaceVariant,
                                fontSize: widget.metrics.fontSize,
                              ),
                            ),
                          )
                        : LayoutBuilder(
                            builder: (context, constraints) {
                              final contentHeight =
                                  filtered.length * widget.metrics.itemHeight +
                                  widget.metrics.menuPadding.vertical;
                              final maxOffset = max(
                                0.0,
                                contentHeight - constraints.maxHeight,
                              );
                              _scrollController ??= ScrollController(
                                initialScrollOffset:
                                    ((_initialIndex - 2) *
                                            widget.metrics.itemHeight)
                                        .clamp(0.0, maxOffset),
                              );
                              Widget buildRow(BuildContext ctx, int i) {
                                final entry = filtered[i];
                                final isSelected =
                                    widget.initialValue != null &&
                                    entry.value == widget.initialValue;
                                return InkWell(
                                  onTap: entry.enabled
                                      ? () => Navigator.of(
                                          context,
                                        ).pop(entry.value)
                                      : null,
                                  child: SizedBox(
                                    width: double.infinity,
                                    height: widget.metrics.itemHeight,
                                    child: LayoutBuilder(
                                      // חישוב רוחב התווית כבר מחסיר את ריפוד השורה.
                                      builder: (ctx, constraints) =>
                                          buildAppMenuRowContent(
                                            context,
                                            widget.metrics,
                                            label: entry.label,
                                            labelWidget: entry.labelWidget,
                                            maxWidth: constraints.maxWidth,
                                            icon: entry.icon,
                                            trailing: entry.trailing,
                                            isSelected: isSelected,
                                            isDestructive: entry.isDestructive,
                                            enabled: entry.enabled,
                                            reserveTrailingGap:
                                                entry.reserveTrailingGap,
                                            trailingReservedWidth:
                                                entry.trailingReservedWidth,
                                          ),
                                    ),
                                  ),
                                );
                              }

                              // גובה קבוע מאפשר קפיצה לנבחר בלי לבנות את השורות שבדרך.
                              if (!widget.trackItemVisibility) {
                                return ListView.builder(
                                  controller: _scrollController,
                                  padding: widget.metrics.menuPadding,
                                  itemExtent: widget.metrics.itemHeight,
                                  itemCount: filtered.length,
                                  itemBuilder: buildRow,
                                );
                              }
                              (int, int)? visibleRange;
                              Widget? list;
                              return CustomScrollView(
                                controller: _scrollController,
                                semanticChildCount: filtered.length,
                                slivers: [
                                  SliverPadding(
                                    padding: widget.metrics.menuPadding,
                                    sliver: SliverLayoutBuilder(
                                      builder: (context, constraints) {
                                        final height =
                                            widget.metrics.itemHeight;
                                        final first =
                                            (constraints.scrollOffset / height)
                                                .floor();
                                        final end =
                                            ((constraints.scrollOffset +
                                                        constraints
                                                            .remainingPaintExtent) /
                                                    height)
                                                .ceil();
                                        // רק מעבר בין שורות מחליף את תצוגות הגופנים, לא כל פיקסל גלילה.
                                        if (visibleRange == (first, end)) {
                                          return list!;
                                        }
                                        visibleRange = (first, end);
                                        return list =
                                            SliverFixedExtentList.builder(
                                              itemExtent: height,
                                              itemCount: filtered.length,
                                              itemBuilder: (ctx, i) =>
                                                  AppMenuItemVisibility(
                                                    isVisible:
                                                        i >= first && i < end,
                                                    child: buildRow(ctx, i),
                                                  ),
                                            );
                                      },
                                    ),
                                  ),
                                ],
                              );
                            },
                          ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

double _calculateFilterRowWidth(
  AppMenuMetrics metrics,
  List<String> labels,
  TextScaler textScaler,
) {
  // ריפוד ה-Padding העוטף (EdgeInsets.fromLTRB(8, 0, 8, 4)) + רווח בין צ'יפים.
  const double rowHorizontalPadding = 16.0;
  const double chipGap = 6.0;
  // מסגרת הצ'יפ: labelPadding (8+8) + padding (2+2) בניכוי צמצום compact, עם מרווח ביטחון.
  const double chipChrome = 22.0;

  final chipTextStyle = TextStyle(
    fontFamily: AppThemeData.uiFontFamily,
    fontFamilyFallback: AppThemeData.uiFontFamilyFallback,
    fontSize: metrics.fontSize - 1,
  );

  var total = rowHorizontalPadding;
  for (var i = 0; i < labels.length; i++) {
    if (i > 0) total += chipGap;
    final painter = TextPainter(
      text: TextSpan(text: labels[i], style: chipTextStyle),
      textDirection: TextDirection.rtl,
      textScaler: textScaler,
      maxLines: 1,
    )..layout();
    total += painter.width + chipChrome;
  }
  return total;
}
