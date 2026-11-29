import 'package:flutter/foundation.dart';

/// Font choices owned by one reading tab, separate from application defaults.
///
/// A null value inherits the book/default value. Values are copied through the
/// tab snapshot; the notifier is never shared by a clone or a transferred tab.
class TabCommentaryFontSizes extends ChangeNotifier {
  double? _regular;
  double? _pageShape;

  double? get regular => _regular;
  double? get pageShape => _pageShape;

  double regularSize(double inheritedSize) => _regular ?? inheritedSize;
  double pageShapeSize(double inheritedSize) => _pageShape ?? inheritedSize;

  void setRegular(double size, {required double inheritedSize}) {
    final next = size == inheritedSize ? null : _valid(size);
    if (_regular == next) return;
    _regular = next;
    notifyListeners();
  }

  void setPageShape(double size, {required double inheritedSize}) {
    final next = size == inheritedSize ? null : _valid(size);
    if (_pageShape == next) return;
    _pageShape = next;
    notifyListeners();
  }

  Map<String, double>? toJson() {
    if (_regular == null && _pageShape == null) return null;
    return {
      'regular': ?_regular,
      'pageShape': ?_pageShape,
    };
  }

  void restore(Object? json) {
    final map = json is Map ? json : const {};
    final regular = _valid(map['regular']);
    final pageShape = _valid(map['pageShape']);
    if (_regular == regular && _pageShape == pageShape) return;
    _regular = regular;
    _pageShape = pageShape;
    notifyListeners();
  }

  static double? _valid(Object? value) {
    if (value is! num) return null;
    final size = value.toDouble();
    return size.isFinite && size >= 10 && size <= 40 ? size : null;
  }
}
