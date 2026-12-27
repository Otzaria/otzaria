part of 'app_top_bar.dart';

enum _AdaptiveTopBarSlot { leading, middle, trailing }

class _AdaptiveTopBarToolbar extends StatelessWidget {
  final Widget? leading;
  final Widget? middle;
  final Widget? trailing;
  final double middleSpacing;
  final double minMiddleWidth;
  final double minTrailingWidth;
  final bool Function(double centerWidth)? centerFits;
  final AppTopBarFoldGate foldGate;

  const _AdaptiveTopBarToolbar({
    required this.leading,
    required this.middle,
    required this.trailing,
    required this.middleSpacing,
    required this.minMiddleWidth,
    required this.minTrailingWidth,
    required this.centerFits,
    required this.foldGate,
  });

  @override
  Widget build(BuildContext context) {
    return _AdaptiveTopBarMultiChildLayout(
      delegate: _AdaptiveTopBarLayout(
        textDirection: Directionality.of(context),
        middleSpacing: middleSpacing,
        minMiddleWidth: minMiddleWidth,
        minTrailingWidth: minTrailingWidth,
        centerFits: centerFits,
        foldGate: foldGate,
      ),
      children: [
        if (leading != null)
          LayoutId(id: _AdaptiveTopBarSlot.leading, child: leading!),
        if (middle != null)
          LayoutId(id: _AdaptiveTopBarSlot.middle, child: middle!),
        if (trailing != null)
          LayoutId(id: _AdaptiveTopBarSlot.trailing, child: trailing!),
      ],
    );
  }
}

class _AdaptiveTopBarMultiChildLayout extends CustomMultiChildLayout {
  const _AdaptiveTopBarMultiChildLayout({
    required _AdaptiveTopBarLayout super.delegate,
    super.children,
  });

  @override
  RenderCustomMultiChildLayoutBox createRenderObject(BuildContext context) =>
      _RenderAdaptiveTopBar(delegate: delegate);
}

/// מקפל פריטי התחלה לפי המרכז שנשאר בפועל: פורס כשהם בסרגל, ואם המרכז לא
/// מתאים ל-[_AdaptiveTopBarLayout.centerFits] מקפל עוד אחד ופורס שוב. פריטי
/// הסיום גמישים ותופסים את מה שהתפנה, ולכן אי אפשר לדעת את המרכז מראש.
class _RenderAdaptiveTopBar extends RenderCustomMultiChildLayoutBox {
  _RenderAdaptiveTopBar({required super.delegate});

  @override
  void performLayout() {
    final layout = delegate as _AdaptiveTopBarLayout;
    final fits = layout.centerFits;
    final gate = layout.foldGate;
    if (fits == null) {
      gate.extraFolds = 0;
      super.performLayout();
      return;
    }

    RenderBox? leading;
    for (var child = firstChild; child != null; child = childAfter(child)) {
      final data = child.parentData! as MultiChildLayoutParentData;
      if (data.id == _AdaptiveTopBarSlot.leading) leading = child;
    }
    // השורה קוראת את השער בפריסה שלה, ולכן כל שינוי בו מחייב לפרוס אותה שוב.
    void setExtraFolds(int extraFolds) => invokeLayoutCallback((_) {
      gate.extraFolds = extraFolds;
      leading?.markNeedsLayout();
    });
    if (gate.extraFolds != 0) setExtraFolds(0);
    super.performLayout();
    if (leading == null) return;
    var leadingWidth = leading.size.width;
    while (gate.hasVisibleFoldable && !fits(layout.centerWidth)) {
      setExtraFolds(gate.extraFolds + 1);
      super.performLayout();
      // אין עוד מה לקפל.
      if (leading.size.width >= leadingWidth) return;
      leadingWidth = leading.size.width;
    }
  }
}

class _AdaptiveTopBarLayout extends MultiChildLayoutDelegate {
  final TextDirection textDirection;
  final double middleSpacing;
  final double minMiddleWidth;
  final double minTrailingWidth;
  final bool Function(double centerWidth)? centerFits;
  final AppTopBarFoldGate foldGate;

  /// הרוחב שהמרכז קיבל בפריסה האחרונה.
  double centerWidth = double.infinity;

  _AdaptiveTopBarLayout({
    required this.textDirection,
    required this.middleSpacing,
    required this.minMiddleWidth,
    required this.minTrailingWidth,
    required this.centerFits,
    required this.foldGate,
  });

  @override
  void performLayout(Size size) {
    var leadingSize = Size.zero;
    var trailingSize = Size.zero;
    var middleSize = Size.zero;
    centerWidth = double.infinity;

    final hasMiddle = hasChild(_AdaptiveTopBarSlot.middle);
    final hasTrailing = hasChild(_AdaptiveTopBarSlot.trailing);

    final middleReserve = hasMiddle ? minMiddleWidth : 0.0;
    final spacingReserve = hasMiddle ? middleSpacing * 2 : 0.0;
    final trailingReserve = hasTrailing ? minTrailingWidth : 0.0;

    if (hasChild(_AdaptiveTopBarSlot.leading)) {
      // הפקדים הקבועים קודמים לרוחב המרכז המזערי; הכותרת מצטמצמת כשצריך.
      final maxLeadingWidth = math.max(
        0.0,
        size.width - spacingReserve - trailingReserve,
      );

      leadingSize = layoutChild(
        _AdaptiveTopBarSlot.leading,
        BoxConstraints(maxWidth: maxLeadingWidth, maxHeight: size.height),
      );
    }

    if (hasTrailing) {
      final maxTrailingWidth = math.max(
        trailingReserve,
        size.width - leadingSize.width - middleReserve - spacingReserve,
      );

      trailingSize = layoutChild(
        _AdaptiveTopBarSlot.trailing,
        BoxConstraints(maxWidth: maxTrailingWidth, maxHeight: size.height),
      );
    }

    if (hasMiddle) {
      final maxMiddleWidth = math.max(
        0.0,
        size.width - leadingSize.width - trailingSize.width - spacingReserve,
      );

      centerWidth = maxMiddleWidth;
      middleSize = layoutChild(
        _AdaptiveTopBarSlot.middle,
        BoxConstraints(maxWidth: maxMiddleWidth, maxHeight: size.height),
      );
    }

    final leadingX = textDirection == TextDirection.rtl
        ? size.width - leadingSize.width
        : 0.0;

    final trailingX = textDirection == TextDirection.rtl
        ? 0.0
        : size.width - trailingSize.width;

    if (hasChild(_AdaptiveTopBarSlot.leading)) {
      positionChild(
        _AdaptiveTopBarSlot.leading,
        Offset(leadingX, (size.height - leadingSize.height) / 2),
      );
    }

    if (hasTrailing) {
      positionChild(
        _AdaptiveTopBarSlot.trailing,
        Offset(trailingX, (size.height - trailingSize.height) / 2),
      );
    }

    if (hasMiddle) {
      final leftBoundary = textDirection == TextDirection.rtl
          ? trailingSize.width + middleSpacing
          : leadingSize.width + middleSpacing;

      final rightBoundary = textDirection == TextDirection.rtl
          ? size.width - leadingSize.width - middleSpacing
          : size.width - trailingSize.width - middleSpacing;

      final idealX = (size.width - middleSize.width) / 2;

      final maxX = math.max(leftBoundary, rightBoundary - middleSize.width);

      final middleX = idealX.clamp(leftBoundary, maxX).toDouble();

      positionChild(
        _AdaptiveTopBarSlot.middle,
        Offset(middleX, (size.height - middleSize.height) / 2),
      );
    }
  }

  @override
  bool shouldRelayout(covariant _AdaptiveTopBarLayout oldDelegate) {
    return oldDelegate.textDirection != textDirection ||
        oldDelegate.middleSpacing != middleSpacing ||
        oldDelegate.minMiddleWidth != minMiddleWidth ||
        oldDelegate.minTrailingWidth != minTrailingWidth ||
        oldDelegate.centerFits != centerFits;
  }
}
