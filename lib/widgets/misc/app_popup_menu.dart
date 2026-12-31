import 'dart:async';
import 'dart:math';
import 'dart:ui' show SemanticsRole;

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:otzaria_icons/otzaria_icons.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:otzaria/shortcuts/shortcut_helper.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria_context_menu/otzaria_context_menu.dart' as menu;
import 'package:otzaria_context_menu/otzaria_context_menu.dart'
    show AppMenuEntry, holdMenuKeysUntilRelease;
import 'package:otzaria/widgets/misc/app_menu_presentation.dart';
import 'package:otzaria/widgets/misc/page_keys.dart';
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
          child: ExcludeFocus(
            excluding: !widget.enabled,
            child: BarButton.icon(
              tooltip: widget.tooltip ?? '',
              icon: widget.iconData!,
              iconWidget: widget.icon,
              compact: isCompact,
              selected: _isMenuOpen,
              onPressed: _showAdaptiveMenu,
            ),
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

/// המקשים שסוגרים תפריט, ושהחזקתם הייתה פותחת אותו שוב או סוגרת שכבה נוספת.
const _menuClosingKeys = [
  LogicalKeyboardKey.enter,
  LogicalKeyboardKey.numpadEnter,
  LogicalKeyboardKey.space,
  LogicalKeyboardKey.escape,
];

Future<T?> _pushAnchoredMenu<T>(
  NavigatorState navigator,
  ModalRoute<dynamic>? owner,
  PopupRoute<T> menu,
) async {
  final menus = owner == null
      ? null
      : _anchoredMenusByOwner.putIfAbsent(owner, () => {});
  menus?.add(menu);
  try {
    return await navigator.push(menu);
  } finally {
    holdMenuKeysUntilRelease(
      _menuClosingKeys
          .where(HardwareKeyboard.instance.isLogicalKeyPressed)
          .toList(),
    );
    menus?.remove(menu);
    if (menus?.isEmpty ?? false) _anchoredMenusByOwner.remove(owner);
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

/// [alignToEnd] — קצה הסיום של התפריט מיושר לקצה הסיום של העוגן, במקום הצד
/// המרווח בחלון: לערך שבסוף שורה, שהתפריט שלו נפתח לכיוון השורה.
Future<T?> showAnchoredAppMenu<T>({
  required BuildContext context,
  required BuildContext anchorContext,
  required List<PopupMenuEntry<T>> Function(AppMenuMetrics metrics)
  itemsBuilder,
  PopupMenuPosition position = PopupMenuPosition.under,
  Offset offset = const Offset(0, 4),
  T? initialValue,
  double? minWidth,
  bool alignToEnd = false,
  List<PopupMenuEntry<T>> Function(AppMenuMetrics metrics)? pinnedItemsBuilder,
}) async {
  final metrics =
      Theme.of(context).extension<AppMenuMetrics>() ??
      AppMenuMetrics.create(compactMenus: false);
  // ה-route של התפריט נבנה תחת ה-Navigator ולא יורש את ה-Directionality של
  // הפותח (למשל הגדרות באנגלית) — לוכדים ועוטפים כל פריט.
  final textDirection = Directionality.of(context);
  List<PopupMenuEntry<T>> wrap(List<PopupMenuEntry<T>> entries) => entries
      .map<PopupMenuEntry<T>>(
        (item) => _DirectionalMenuEntry<T>(
          textDirection: textDirection,
          inner: item,
        ),
      )
      .toList();
  final items = wrap(itemsBuilder(metrics));
  final pinned = wrap(pinnedItemsBuilder?.call(metrics) ?? const []);
  if (items.isEmpty && pinned.isEmpty) return null;

  final renderBox = anchorContext.findRenderObject() as RenderBox;
  final overlay = Overlay.of(context).context.findRenderObject() as RenderBox;
  final targetRect = MatrixUtils.transformRect(
    renderBox.getTransformTo(overlay),
    Offset.zero & renderBox.size,
  );

  final menuHeight =
      [...pinned, ...items].fold<double>(
        metrics.menuPadding.vertical,
        (sum, item) => sum + item.height,
      ) +
      (pinned.isNotEmpty && items.isNotEmpty ? metrics.dividerHeight : 0) +
      8;
  final spaceAbove = targetRect.top;
  final spaceBelow = overlay.size.height - targetRect.bottom;
  final preferBelow = position == PopupMenuPosition.under;
  final shouldOpenBelow = preferBelow
      ? (spaceBelow >= menuHeight || spaceBelow >= spaceAbove)
      : !(spaceAbove >= menuHeight || spaceAbove >= spaceBelow);

  final navigator = Navigator.of(context);
  final localizations = MaterialLocalizations.of(context);
  return _pushAnchoredMenu(
    navigator,
    ModalRoute.of(anchorContext),
    _AnchoredMenuRoute<T>(
      anchorRect: targetRect,
      overlaySize: overlay.size,
      gap: offset.dy,
      opensBelow: shouldOpenBelow,
      alignRight: alignToEnd ? textDirection == TextDirection.ltr : null,
      items: items,
      pinnedItems: pinned,
      dividerHeight: metrics.dividerHeight,
      initialValue: initialValue,
      transitionDuration: AppMotion.duration(context, AppTokens.animPanelSlide),
      // רוחב מינימלי: רוחב הטריגר, או רוחב התוכן הרצוי (calculateAppMenuPreferredWidth) — הגדול מביניהם.
      // התוכן בפועל עדיין קובע את הרוחב הסופי (IntrinsicWidth בתוך _AnchoredMenu).
      constraints: BoxConstraints(
        minWidth: max(targetRect.width, minWidth ?? 0.0),
      ),
      semanticLabel: switch (defaultTargetPlatform) {
        TargetPlatform.iOS || TargetPlatform.macOS => null,
        _ => localizations.popupMenuLabel,
      },
      barrierLabel: localizations.menuDismissLabel,
      capturedThemes: InheritedTheme.capture(
        from: context,
        to: navigator.context,
      ),
    ),
  );
}

/// ה-route של [showAnchoredAppMenu]: כמו showMenu של Flutter, אבל התפריט גדל
/// מהכפתור — כלפי מטה מתחתיו וכלפי מעלה מעליו (ב-showMenu הקצה העליון תמיד קבוע).
class _AnchoredMenuRoute<T> extends PopupRoute<T> {
  _AnchoredMenuRoute({
    required this.anchorRect,
    required this.overlaySize,
    required this.gap,
    required this.opensBelow,
    required this.alignRight,
    required this.transitionDuration,
    required this.items,
    required this.pinnedItems,
    required this.dividerHeight,
    required this.initialValue,
    required this.constraints,
    required this.semanticLabel,
    required this.barrierLabel,
    required this.capturedThemes,
  }) : itemKeys = [
         for (final _ in [...pinnedItems, ...items]) GlobalKey(),
       ],
       super(traversalEdgeBehavior: TraversalEdgeBehavior.closedLoop);

  final Rect anchorRect;
  final Size overlaySize;
  final double gap;
  final bool opensBelow;

  /// null: לפי הצד המרווח בחלון.
  final bool? alignRight;
  final List<PopupMenuEntry<T>> items;

  /// מעל הרשימה הנגללת ותמיד גלויים; לעולם אינם הנבחר.
  final List<PopupMenuEntry<T>> pinnedItems;
  final double dividerHeight;

  /// מפתח לכל פריט ב-[allItems].
  final List<GlobalKey> itemKeys;

  List<PopupMenuEntry<T>> get allItems => [...pinnedItems, ...items];
  final T? initialValue;
  final BoxConstraints constraints;
  final String? semanticLabel;
  final CapturedThemes capturedThemes;

  @override
  final String barrierLabel;

  @override
  Color? get barrierColor => null;

  @override
  bool get barrierDismissible => true;

  @override
  final Duration transitionDuration;

  CurvedAnimation? _animation;

  @override
  Animation<double> createAnimation() => _animation ??= CurvedAnimation(
    parent: super.createAnimation(),
    curve: Curves.linear,
    reverseCurve: const Interval(0.0, 2.0 / 3.0),
  );

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) {
    final indexInItems = initialValue == null
        ? -1
        : items.indexWhere((item) => item.represents(initialValue));
    final selectedIndex = indexInItems < 0
        ? -1
        : indexInItems + pinnedItems.length;
    if (selectedIndex >= 0) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final itemContext = itemKeys[selectedIndex].currentContext;
        if (itemContext != null) Scrollable.ensureVisible(itemContext);
      });
    }
    final mediaQuery = MediaQuery.of(context);
    return MediaQuery.removePadding(
      context: context,
      removeTop: true,
      removeBottom: true,
      removeLeft: true,
      removeRight: true,
      child: CustomSingleChildLayout(
        delegate: _AnchoredMenuLayout(
          anchorRect: anchorRect,
          overlaySize: overlaySize,
          gap: gap,
          opensBelow: opensBelow,
          alignRight: alignRight,
          textDirection: Directionality.of(context),
          padding: mediaQuery.padding,
          avoidBounds: DisplayFeatureSubScreen.avoidBounds(mediaQuery).toSet(),
        ),
        child: capturedThemes.wrap(
          _AnchoredMenu<T>(route: this, selectedIndex: selectedIndex),
        ),
      ),
    );
  }

  @override
  void dispose() {
    _animation?.dispose();
    super.dispose();
  }
}

/// מיקום כמו של showMenu, חוץ מהקצה הצמוד לכפתור: הוא נשאר במקומו לאורך כל
/// האנימציה, גם כשהתפריט מעל הכפתור ([childSize] הוא הגודל הנוכחי באנימציה).
class _AnchoredMenuLayout extends SingleChildLayoutDelegate {
  const _AnchoredMenuLayout({
    required this.anchorRect,
    required this.overlaySize,
    required this.gap,
    required this.opensBelow,
    required this.alignRight,
    required this.textDirection,
    required this.padding,
    required this.avoidBounds,
  });

  static const double _screenPadding = 8;

  final Rect anchorRect;
  final Size overlaySize;
  final double gap;
  final bool opensBelow;
  final bool? alignRight;
  final TextDirection textDirection;
  final EdgeInsets padding;
  final Set<Rect> avoidBounds;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      BoxConstraints.loose(
        constraints.biggest,
      ).deflate(const EdgeInsets.all(_screenPadding) + padding);

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    final spaceLeft = this.anchorRect.left;
    final spaceRight = overlaySize.width - this.anchorRect.right;
    final alignRight =
        this.alignRight ??
        (spaceLeft > spaceRight ||
            (spaceLeft == spaceRight && textDirection == TextDirection.rtl));
    final anchorRect = this.anchorRect.shift(
      Offset(
        alignRight ? size.width - overlaySize.width : 0,
        opensBelow ? 0 : size.height - overlaySize.height,
      ),
    );
    var x = alignRight ? anchorRect.right - childSize.width : anchorRect.left;
    var y = opensBelow
        ? anchorRect.bottom + gap
        : anchorRect.top - gap - childSize.height;

    final screen =
        DisplayFeatureSubScreen.subScreensInBounds(
          Offset.zero & size,
          avoidBounds,
        ).reduce(
          (a, b) =>
              (b.center - anchorRect.center).distance <
                  (a.center - anchorRect.center).distance
              ? b
              : a,
        );
    final left = screen.left + _screenPadding + padding.left;
    final right = screen.right - _screenPadding - padding.right;
    final top = screen.top + _screenPadding + padding.top;
    final bottom = screen.bottom - _screenPadding - padding.bottom;
    if (x < left) {
      x = left;
    } else if (x + childSize.width > right) {
      x = right - childSize.width;
    }
    if (y < top) {
      y = top;
    } else if (y + childSize.height > bottom) {
      y = bottom - childSize.height;
    }
    return Offset(x, y);
  }

  @override
  bool shouldRelayout(_AnchoredMenuLayout oldDelegate) =>
      anchorRect != oldDelegate.anchorRect ||
      overlaySize != oldDelegate.overlaySize ||
      gap != oldDelegate.gap ||
      opensBelow != oldDelegate.opensBelow ||
      alignRight != oldDelegate.alignRight ||
      textDirection != oldDelegate.textDirection ||
      padding != oldDelegate.padding ||
      !setEquals(avoidBounds, oldDelegate.avoidBounds);
}

/// גוף התפריט כמו ב-showMenu: הרוחב נפתח ראשון, ואחריו הגובה והפריטים בזה
/// אחר זה — מהפריט הצמוד לכפתור והלאה.
class _AnchoredMenu<T> extends StatelessWidget {
  const _AnchoredMenu({required this.route, required this.selectedIndex});

  final _AnchoredMenuRoute<T> route;
  final int selectedIndex;

  @override
  Widget build(BuildContext context) {
    final animation = route.animation!;
    final theme = Theme.of(context);
    final menuTheme = PopupMenuTheme.of(context);
    final menuPadding =
        (menuTheme.menuPadding ?? const EdgeInsets.symmetric(vertical: 8))
            .resolve(Directionality.of(context));
    final allItems = route.allItems;
    final pinnedCount = route.pinnedItems.length;
    final count = allItems.length;
    final unit = 1.0 / (count + 1.5);
    // ב"לבן" בבהיר הפריט הנבחר מסומן גם בקו למעלה ולמטה. בצדדים הוא נוגע
    // במסגרת התפריט, ולכן שם אין קו שני.
    final selectedBorder = AppSurfaces.selectedBorder(context);
    Widget selected(Widget item) => selectedBorder == null
        ? ColoredBox(color: theme.highlightColor, child: item)
        : DecoratedBox(
            decoration: BoxDecoration(
              color: theme.highlightColor,
              border: Border.symmetric(
                horizontal: BorderSide(
                  color: selectedBorder,
                  width: AppTokens.borderThin,
                ),
              ),
            ),
            child: item,
          );
    final width = CurveTween(curve: Interval(0.0, unit));
    final height = CurveTween(curve: Interval(0.0, unit * count));

    Widget item(int i) {
      final start = ((route.opensBelow ? i : count - 1 - i) + 1) * unit;
      final opacity = Interval(start, min(start + 1.5 * unit, 1.0));
      return FadeTransition(
        key: route.itemKeys[i],
        opacity: animation.drive(CurveTween(curve: opacity)),
        child: i == selectedIndex ? selected(allItems[i]) : allItems[i],
      );
    }

    return FadeTransition(
      opacity: CurveTween(
        curve: const Interval(0.0, 1.0 / 3.0),
      ).animate(animation),
      child: Material(
        type: MaterialType.card,
        shape: menuTheme.shape ?? AppTokens.roundedShape,
        color: menuTheme.color ?? theme.colorScheme.surfaceContainer,
        elevation: menuTheme.elevation ?? AppTokens.elevation2,
        shadowColor: menuTheme.shadowColor ?? theme.colorScheme.shadow,
        surfaceTintColor: menuTheme.surfaceTintColor ?? Colors.transparent,
        child: AnimatedBuilder(
          animation: animation,
          builder: (context, child) => Align(
            alignment: route.opensBelow
                ? AlignmentDirectional.topEnd
                : AlignmentDirectional.bottomEnd,
            widthFactor: width.evaluate(animation),
            heightFactor: height.evaluate(animation),
            child: child,
          ),
          child: ConstrainedBox(
            constraints: route.constraints,
            child: IntrinsicWidth(
              stepWidth: 56,
              child: Semantics(
                role: SemanticsRole.menu,
                scopesRoute: true,
                namesRoute: true,
                explicitChildNodes: true,
                label: route.semanticLabel,
                child: _MenuKeyboardTraversal(
                  hasPinned: pinnedCount > 0,
                  selectedItem: selectedIndex < 0 || pinnedCount > 0
                      ? null
                      : route.itemKeys[selectedIndex],
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (pinnedCount > 0)
                        Padding(
                          padding: EdgeInsets.only(top: menuPadding.top),
                          child: ListBody(
                            children: [
                              for (var i = 0; i < pinnedCount; i++) item(i),
                            ],
                          ),
                        ),
                      if (pinnedCount > 0 && route.items.isNotEmpty)
                        PopupMenuDivider(height: route.dividerHeight),
                      Flexible(
                        child: SingleChildScrollView(
                          padding: pinnedCount > 0
                              ? menuPadding.copyWith(top: 0)
                              : menuPadding,
                          child: ListBody(
                            children: [
                              for (var i = pinnedCount; i < count; i++) item(i),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// המקלדת בתפריט: המעבר הראשון (חץ או Tab) נוחת על הפריט הנבחר, ו-Home/End על
/// הפריט הראשון והאחרון.
class _MenuKeyboardTraversal extends StatefulWidget {
  const _MenuKeyboardTraversal({
    required this.hasPinned,
    required this.selectedItem,
    required this.child,
  });

  final bool hasPinned;
  final GlobalKey? selectedItem;
  final Widget child;

  @override
  State<_MenuKeyboardTraversal> createState() => _MenuKeyboardTraversalState();
}

class _MenuKeyboardTraversalState extends State<_MenuKeyboardTraversal> {
  late final _policy = _MenuTraversalPolicy(
    hasPinned: widget.hasPinned,
    selectedItem: widget.selectedItem,
  );

  KeyEventResult _onKeyEvent(FocusNode node, KeyEvent event) {
    final key = event.logicalKey;
    final toEnd = key == LogicalKeyboardKey.end;
    if (event is KeyUpEvent ||
        (!toEnd && key != LogicalKeyboardKey.home) ||
        !ShortcutHelper.hasNoModifiers) {
      return KeyEventResult.ignored;
    }
    _policy.focusEdge(node, last: toEnd);
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) => FocusTraversalGroup(
    policy: _policy,
    // מחזיק את הפוקוס בפתיחה, כדי שגם המקש הראשון יעבור דרך המדיניות.
    child: Focus(
      autofocus: true,
      skipTraversal: true,
      onKeyEvent: _onKeyEvent,
      child: widget.child,
    ),
  );
}

/// חצים עוברים בין האזור הקבוע לחלק הגלוי של הרשימה, ולא לפריטים שנגללו
/// אל מאחורי האזור; Tab ושאר המעברים לפי סדר הפריטים.
class _MenuTraversalPolicy extends WidgetOrderTraversalPolicy {
  _MenuTraversalPolicy({required this.hasPinned, required this.selectedItem});

  final bool hasPinned;
  final GlobalKey? selectedItem;

  void _focus(FocusNode target) => requestFocusCallback(
    target,
    alignmentPolicy: ScrollPositionAlignmentPolicy.explicit,
    alignment: 0.5,
  );

  void focusEdge(FocusNode node, {required bool last}) {
    final nodes = sortDescendants(
      node.nearestScope!.traversalDescendants,
      node,
    ).toList();
    if (nodes.isNotEmpty) _focus(last ? nodes.last : nodes.first);
  }

  /// הפריט הנבחר, כל עוד לא עברו לאף פריט.
  FocusNode? _entryNode(Iterable<FocusNode> nodes, FocusNode? focused) {
    final selected = selectedItem?.currentContext;
    if (selected == null || nodes.contains(focused)) return null;
    for (final node in nodes) {
      var within = false;
      node.context!.visitAncestorElements((element) {
        within = identical(element, selected);
        return !within;
      });
      if (within) return node;
    }
    return null;
  }

  bool _enterSelected(FocusNode currentNode) {
    final scope = currentNode.nearestScope!;
    final target = _entryNode(scope.traversalDescendants, scope.focusedChild);
    if (target == null) return false;
    _focus(target);
    return true;
  }

  @override
  bool next(FocusNode currentNode) =>
      _enterSelected(currentNode) || super.next(currentNode);

  @override
  bool inDirection(FocusNode currentNode, TraversalDirection direction) {
    if (direction != TraversalDirection.up &&
        direction != TraversalDirection.down) {
      return super.inDirection(currentNode, direction);
    }
    if (_enterSelected(currentNode)) return true;
    final down = direction == TraversalDirection.down;
    final scope = currentNode.nearestScope!;
    final focused = scope.focusedChild;
    final nodes = sortDescendants(scope.traversalDescendants, currentNode);
    if (!hasPinned) {
      if (nodes.isEmpty || nodes.contains(focused)) {
        return super.inDirection(currentNode, direction);
      }
      _focus(down ? nodes.first : nodes.last);
      return true;
    }
    final pinned = nodes.where((n) => _viewportOf(n) == null).toList();
    final list = nodes.where((n) => _viewportOf(n) != null).toList();
    FocusNode? target;
    if (!nodes.contains(focused)) {
      target = down ? nodes.firstOrNull : pinned.lastOrNull;
    } else if (pinned.isNotEmpty && list.isNotEmpty) {
      final top = _viewportOf(list.first)!.top;
      final firstShown = list.firstWhere(
        (n) => n.rect.top >= top - 0.5,
        orElse: () => list.first,
      );
      if (down && focused == pinned.last) target = firstShown;
      if (!down && focused == firstShown) target = pinned.last;
    }
    if (target == null) return down ? next(currentNode) : previous(currentNode);
    requestFocusCallback(
      target,
      alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtStart,
    );
    return true;
  }

  static Rect? _viewportOf(FocusNode node) {
    final box =
        Scrollable.maybeOf(node.context!)?.context.findRenderObject()
            as RenderBox?;
    return box == null
        ? null
        : MatrixUtils.transformRect(
            box.getTransformTo(null),
            Offset.zero & box.size,
          );
  }
}

class _DirectionalMenuEntry<T> extends PopupMenuEntry<T> {
  final PopupMenuEntry<T> inner;
  final TextDirection textDirection;

  const _DirectionalMenuEntry({
    required this.inner,
    required this.textDirection,
  });

  @override
  double get height => inner.height;

  @override
  bool represents(T? value) => inner.represents(value);

  @override
  State<_DirectionalMenuEntry<T>> createState() =>
      _DirectionalMenuEntryState<T>();
}

class _DirectionalMenuEntryState<T> extends State<_DirectionalMenuEntry<T>> {
  @override
  Widget build(BuildContext context) => Directionality(
    textDirection: widget.textDirection,
    child: widget.inner,
  );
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
  final FocusNode _entryFocus = FocusNode();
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
    _entryFocus.dispose();
    _scrollController?.dispose();
    super.dispose();
  }

  /// חץ למטה בשדה נכנס לרשימה: לפריט הנבחר, ואם אינו מוצג - לראשון.
  KeyEventResult _onSearchKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent ||
        event.logicalKey != LogicalKeyboardKey.arrowDown ||
        !ShortcutHelper.hasNoModifiers) {
      return handlePageKeys(context, event);
    }
    final index = _entryIndex(_filteredEntries);
    if (index < 0) return KeyEventResult.handled;
    // צומת שהשורה שלו נגללה או סוננה החוצה שומר context, אבל אין לו הורה.
    if (_entryFocus.parent != null) {
      _entryFocus.requestFocus();
    } else if (_scrollController?.hasClients == true) {
      _scrollController!.jumpTo(
        ((index - 2) * widget.metrics.itemHeight).clamp(
          0.0,
          _scrollController!.position.maxScrollExtent,
        ),
      );
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _entryFocus.parent != null) _entryFocus.requestFocus();
      });
    }
    return KeyEventResult.handled;
  }

  int _entryIndex(List<AppMenuEntry<T>> entries) {
    final selected = widget.initialValue == null
        ? -1
        : entries.indexWhere((e) => e.value == widget.initialValue);
    return selected >= 0 ? selected : entries.indexWhere((e) => e.enabled);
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
    final entryIndex = _entryIndex(filtered);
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
                    child: Focus(
                      canRequestFocus: false,
                      skipTraversal: true,
                      onKeyEvent: _onSearchKey,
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
                                  focusNode: i == entryIndex
                                      ? _entryFocus
                                      : null,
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

Widget buildAppMenuRowContent(
  BuildContext context,
  AppMenuMetrics metrics, {
  required String label,
  double? maxWidth,
  Widget? labelWidget,
  IconData? icon,
  Widget? trailing,
  bool isSelected = false,
  bool isDestructive = false,
  bool enabled = true,
  bool reserveTrailingGap = false,
  double trailingReservedWidth = 0,
}) => menu.buildAppMenuRowContent(
  context,
  metrics,
  presentation: createAppMenuPresentation(context, metrics: metrics),
  label: label,
  maxWidth: maxWidth,
  labelWidget: labelWidget,
  icon: icon,
  trailing: trailing,
  isSelected: isSelected,
  isDestructive: isDestructive,
  enabled: enabled,
  reserveTrailingGap: reserveTrailingGap,
  trailingReservedWidth: trailingReservedWidth,
);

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

PopupMenuEntry<T> buildAppPopupMenuItem<T>(
  BuildContext context,
  AppMenuEntry<T> entry,
  AppMenuMetrics metrics,
  T? selectedValue, {
  Key? key,
}) {
  final isSelected = selectedValue != null && entry.value == selectedValue;

  return PopupMenuItem<T>(
    key: key,
    value: entry.value,
    enabled: entry.enabled,
    height: metrics.itemHeight,
    // padding: EdgeInsets.zero — הריפוד מנוהל ב-buildAppMenuRowContent
    // כדי שהצבע הנבחר יכסה שורה שלמה
    padding: EdgeInsets.zero,
    child: buildAppMenuRowContent(
      context,
      metrics,
      label: entry.label,
      labelWidget: entry.labelWidget,
      icon: entry.icon,
      trailing: entry.trailing,
      isSelected: isSelected,
      isDestructive: entry.isDestructive,
      enabled: entry.enabled,
    ),
  );
}

PopupMenuEntry<T> buildAppCustomPopupMenuItem<T>({
  required BuildContext context,
  required AppMenuMetrics metrics,
  required Widget child,
  bool enabled = false,
  double? height,
  EdgeInsets padding = EdgeInsets.zero,
}) {
  return PopupMenuItem<T>(
    enabled: enabled,
    height: height ?? metrics.itemHeight,
    padding: padding,
    child: child,
  );
}

class AppMenuRowEntry<T> extends PopupMenuEntry<T> {
  final Widget child;

  @override
  final double height;

  const AppMenuRowEntry({
    super.key,
    required this.child,
    required this.height,
  });

  @override
  bool represents(T? value) => false;

  @override
  State<AppMenuRowEntry<T>> createState() => _AppMenuRowEntryState<T>();
}

class _AppMenuRowEntryState<T> extends State<AppMenuRowEntry<T>> {
  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      child: SizedBox(height: widget.height, child: widget.child),
    );
  }
}

ButtonStyle buildAppSubmenuItemStyle(
  BuildContext context,
  AppMenuMetrics metrics,
) => menu.buildAppSubmenuItemStyle(
  context,
  metrics,
  presentation: createAppMenuPresentation(context, metrics: metrics),
);

PopupMenuEntry<T> buildAppSubmenuPopupMenuItem<T>({
  required BuildContext context,
  required AppMenuMetrics metrics,
  required String label,
  IconData? icon,
  required List<PopupMenuEntry<T>> menuChildren,
  ValueChanged<T>? onSelected,
}) {
  return buildAppCustomPopupMenuItem<T>(
    context: context,
    metrics: metrics,
    // הכפתור הפנימי הוא שצובע ריחוף ופוקוס ופותח את תת-התפריט. PopupMenuItem
    // מופעל היה צובע שכבת ריחוף נוספת, והשורה נראית כהה משורה רגילה.
    enabled: false,
    // PopupMenuItem מושבת מעמעם כל אייקון שבתוכו ל־0.38; הכפתור הפנימי פעיל,
    // ולכן האייקון והחץ חוזרים לאטימות מלאה.
    child: IconTheme.merge(
      data: const IconThemeData(opacity: 1),
      child: _SubmenuItemWidget<T>(
        metrics: metrics,
        label: label,
        icon: icon,
        menuChildren: menuChildren,
        onSelected: onSelected,
      ),
    ),
  );
}

class _SubmenuItemWidget<T> extends StatefulWidget {
  final AppMenuMetrics metrics;
  final String label;
  final IconData? icon;
  final List<PopupMenuEntry<T>> menuChildren;
  final ValueChanged<T>? onSelected;

  const _SubmenuItemWidget({
    required this.metrics,
    required this.label,
    this.icon,
    required this.menuChildren,
    this.onSelected,
  });

  @override
  State<_SubmenuItemWidget<T>> createState() => _SubmenuItemWidgetState<T>();
}

class _SubmenuItemWidgetState<T> extends State<_SubmenuItemWidget<T>> {
  final _controller = MenuController();

  @override
  Widget build(BuildContext context) {
    final presentation = createAppMenuPresentation(
      context,
      metrics: widget.metrics,
    );
    final itemStyle = buildAppSubmenuItemStyle(context, widget.metrics)
        .copyWith(
          padding: const WidgetStatePropertyAll(EdgeInsets.zero),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        );
    return menu.AppSubmenuButton(
      controller: _controller,
      presentation: presentation,
      preserveFocus: false,
      maxWidth: min(320, MediaQuery.sizeOf(context).width - 16),
      menuStyle: Theme.of(context).menuTheme.style,
      style: itemStyle,
      menuChildren: [
        for (final entry in widget.menuChildren)
          if (entry is PopupMenuItem<T>)
            MenuItemButton(
              style: itemStyle,
              onPressed: !entry.enabled
                  ? null
                  : () {
                      _controller.close();
                      Navigator.of(context).pop();
                      entry.onTap?.call();
                      final value = entry.value;
                      if (value != null) widget.onSelected?.call(value);
                    },
              child: entry.child ?? const SizedBox.shrink(),
            )
          else
            entry,
      ],
      childBuilder: (context, openToRight) => GestureDetector(
        behavior: HitTestBehavior.opaque,
        excludeFromSemantics: true,
        // ריחוף כבר פותח את הילד. לחיצה על שורת האב משאירה אותו פתוח
        // לבחירה, במקום להפעיל שוב את toggle הסגירה של SubmenuButton.
        // ה-padding נמצא בתוך השורה, כך שגם לחיצה בשוליה מטופלת כאן.
        onTap: widget.menuChildren.isEmpty ? null : _controller.open,
        child: buildAppMenuRowContent(
          context,
          widget.metrics,
          label: widget.label,
          icon: widget.icon,
          trailing: presentation.submenuArrowBuilder(
            context,
            openToRight,
            widget.metrics.iconSize,
            null,
          ),
        ),
      ),
      child: const SizedBox.shrink(),
    );
  }
}
