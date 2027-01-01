import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:otzaria/theme/app_tokens.dart';

/// מיקום הרשימה בחלונית: מתחת לשורה שפתחה אותה (או מעליה, כשיש שם יותר
/// מקום), מיושרת לסוף השורה. בחלונית נמוכה היא מכסה חלק מהשורה.
class SearchScopeMenuLayout extends SingleChildLayoutDelegate {
  const SearchScopeMenuLayout({required this.row, required this.textDirection});

  static const double _width = 360;
  static const double _height = 440;
  static const double _minHeight = 280;
  static const double _gap = AppTokens.spaceXS;
  static const double _margin = AppTokens.spaceMD;

  /// השורה, ביחס לחלונית.
  final Rect row;
  final TextDirection textDirection;

  double _below(Size size) => size.height - row.bottom - _gap - _margin;
  double get _above => row.top - _gap - _margin;
  bool _opensBelow(Size size) {
    final below = _below(size);
    return below >= _height || below >= _above;
  }

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) {
    final size = constraints.biggest;
    final beside = _opensBelow(size) ? _below(size) : _above;
    return BoxConstraints.tight(
      Size(
        math.max(0, math.min(_width, size.width - 2 * _margin)),
        math.max(
          0,
          math.min(
            size.height - 2 * _margin,
            beside.clamp(_minHeight, _height),
          ),
        ),
      ),
    );
  }

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    final top = _opensBelow(size)
        ? row.bottom + _gap
        : row.top - _gap - childSize.height;
    return Offset(
      textDirection == TextDirection.rtl
          ? _margin
          : size.width - _margin - childSize.width,
      top.clamp(
        _margin,
        math.max(_margin, size.height - _margin - childSize.height),
      ),
    );
  }

  @override
  bool shouldRelayout(SearchScopeMenuLayout oldDelegate) =>
      row != oldDelegate.row || textDirection != oldDelegate.textDirection;
}
