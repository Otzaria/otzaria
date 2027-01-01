part of 'app_popup_menu.dart';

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
                child: _withPinnedTraversal(
                  pinnedCount > 0,
                  Column(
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

Widget _withPinnedTraversal(bool hasPinned, Widget menu) => !hasPinned
    ? menu
    : FocusTraversalGroup(
        policy: _PinnedMenuTraversalPolicy(),
        // מחזיק את הפוקוס בפתיחה, כדי שגם המקש הראשון יעבור דרך המדיניות.
        child: Focus(autofocus: true, skipTraversal: true, child: menu),
      );

/// חצים עוברים בין האזור הקבוע לחלק הגלוי של הרשימה, ולא לפריטים שנגללו
/// אל מאחורי האזור; Tab ושאר המעברים לפי סדר הפריטים.
class _PinnedMenuTraversalPolicy extends WidgetOrderTraversalPolicy {
  @override
  bool inDirection(FocusNode currentNode, TraversalDirection direction) {
    if (direction != TraversalDirection.up &&
        direction != TraversalDirection.down) {
      return super.inDirection(currentNode, direction);
    }
    final down = direction == TraversalDirection.down;
    final scope = currentNode.nearestScope!;
    final focused = scope.focusedChild;
    final nodes = sortDescendants(scope.traversalDescendants, currentNode);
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
