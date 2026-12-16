import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:otzaria/theme/app_tokens.dart';

/// שני סינוני האיתור (סוג ההתאמה והנושאים) בשורה אחת עם קו מפריד ביניהם
/// (#6893). כשהשורה לא נכנסת ברוחב, הקבוצה השנייה יורדת לשורה משלה, בלי קו
/// ובלי לקטוע צ'יפים.
class LibraryFilterGroupsRow extends MultiChildRenderObjectWidget {
  LibraryFilterGroupsRow({
    super.key,
    required Widget first,
    required Widget second,
  }) : super(
         children: [
           first,
           const VerticalDivider(
             width: 1,
             thickness: 1,
             indent: AppTokens.spaceSM,
             endIndent: AppTokens.spaceSM,
           ),
           second,
         ],
       );

  @override
  RenderLibraryFilterGroupsRow createRenderObject(BuildContext context) =>
      RenderLibraryFilterGroupsRow(Directionality.of(context));

  @override
  void updateRenderObject(
    BuildContext context,
    RenderLibraryFilterGroupsRow renderObject,
  ) => renderObject.textDirection = Directionality.of(context);
}

class _GroupParentData extends ContainerBoxParentData<RenderBox> {}

class RenderLibraryFilterGroupsRow extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _GroupParentData>,
        RenderBoxContainerDefaultsMixin<RenderBox, _GroupParentData> {
  RenderLibraryFilterGroupsRow(this._textDirection);

  TextDirection _textDirection;
  set textDirection(TextDirection value) {
    if (value == _textDirection) return;
    _textDirection = value;
    markNeedsLayout();
  }

  /// שתי הקבוצות בשורה אחת, עם הקו ביניהן.
  bool get isSingleLine => _singleLine;
  bool _singleLine = true;

  RenderBox get _first => firstChild!;
  RenderBox get _divider => childAfter(_first)!;
  RenderBox get _second => lastChild!;

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _GroupParentData) {
      child.parentData = _GroupParentData();
    }
  }

  @override
  double computeMinIntrinsicWidth(double height) => math.max(
    _first.getMinIntrinsicWidth(height),
    _second.getMinIntrinsicWidth(height),
  );

  @override
  double computeMaxIntrinsicWidth(double height) =>
      _first.getMaxIntrinsicWidth(height) +
      _divider.getMaxIntrinsicWidth(height) +
      _second.getMaxIntrinsicWidth(height);

  @override
  double computeMinIntrinsicHeight(double width) =>
      computeMaxIntrinsicWidth(double.infinity) <= width
      ? math.max(
          _first.getMinIntrinsicHeight(double.infinity),
          _second.getMinIntrinsicHeight(double.infinity),
        )
      : _first.getMinIntrinsicHeight(width) +
            _second.getMinIntrinsicHeight(width);

  @override
  double computeMaxIntrinsicHeight(double width) =>
      computeMinIntrinsicHeight(width);

  @override
  Size computeDryLayout(BoxConstraints constraints) =>
      _layout(constraints, ChildLayoutHelper.dryLayoutChild);

  @override
  void performLayout() {
    size = _layout(constraints, ChildLayoutHelper.layoutChild);
  }

  Size _layout(BoxConstraints constraints, ChildLayouter layoutChild) {
    final dry = layoutChild == ChildLayoutHelper.dryLayoutChild;
    // הרוחב הטבעי נמדד בפריסה בשורה אחת ולא ברוחב הפנימי של הצ'יפים, שמדווח
    // פחות מהפריסה בפועל.
    const oneLine = BoxConstraints();
    var first = layoutChild(_first, oneLine);
    var second = layoutChild(_second, oneLine);
    final dividerWidth = _divider.getMaxIntrinsicWidth(double.infinity);
    final singleLine =
        first.width + dividerWidth + second.width <= constraints.maxWidth;
    if (!dry) _singleLine = singleLine;
    final double width;
    final double height;
    if (singleLine) {
      height = math.max(first.height, second.height);
      layoutChild(_divider, BoxConstraints.tightFor(height: height));
      width = first.width + dividerWidth + second.width;
    } else {
      final loose = BoxConstraints(maxWidth: constraints.maxWidth);
      first = layoutChild(_first, loose);
      second = layoutChild(_second, loose);
      layoutChild(_divider, BoxConstraints.tight(Size.zero));
      width = math.max(first.width, second.width);
      height = first.height + second.height;
    }
    final result = constraints.constrain(Size(width, height));
    if (dry) return result;

    // הקבוצה הראשונה בצד שבו מתחילה הקריאה; התוכן ממורכז ברוחב שקיבלנו.
    final rtl = _textDirection == TextDirection.rtl;
    final start = (result.width - width) / 2;
    void place(RenderBox child, double x, double y) =>
        (child.parentData! as _GroupParentData).offset = Offset(x, y);
    if (singleLine) {
      double y(Size s) => (height - s.height) / 2;
      final firstX = rtl ? start + width - first.width : start;
      final secondX = rtl ? start : start + width - second.width;
      place(_first, firstX, y(first));
      place(_second, secondX, y(second));
      place(
        _divider,
        rtl ? secondX + second.width : firstX + first.width,
        0,
      );
    } else {
      place(_first, (result.width - first.width) / 2, 0);
      place(_second, (result.width - second.width) / 2, first.height);
      place(_divider, 0, 0);
    }
    return result;
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    for (final child in [_first, if (_singleLine) _divider, _second]) {
      final parentData = child.parentData! as _GroupParentData;
      context.paintChild(child, offset + parentData.offset);
    }
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      defaultHitTestChildren(result, position: position);
}
