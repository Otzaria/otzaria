// lib/core/input/input_modality.dart

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

/// המצביע האחרון: עכבר או משטח מגע לעומת אצבע או עט.
/// באנדרואיד ו-iOS הוא קובע את צפיפות הממשק; במחשב הצפיפות קבועה.
abstract final class InputModality {
  /// עכבר ומשטח מגע: מצביע עם ריחוף. אצבע, עט ושאר ההתקנים: בלי ריחוף.
  static bool isMouseKind(PointerDeviceKind kind) =>
      kind == PointerDeviceKind.mouse || kind == PointerDeviceKind.trackpad;

  static bool? _lastPointerIsMouse;

  /// כמו [lastPointerIsMouseOf], להחלטה שמתקבלת בלי context. לא בונה מחדש.
  static bool? get lastPointerIsMouse => _lastPointerIsMouse;

  /// true לעכבר, false לאצבע או עט, ו-null לפני אירוע או בלי scope.
  /// הרכיב הקורא נבנה מחדש כשהערך משתנה.
  static bool? lastPointerIsMouseOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<_InputModalityInherited>()
      ?.notifier
      ?.value;
}

/// מפרסם את המצביע האחרון פעם אחת לחלון, בלי מעקב נוסף ב-scope מקונן.
/// [adaptTheme] מתאים את צפיפות הערכה במובייל לשימוש בעכבר.
class InputModalityScope extends StatefulWidget {
  const InputModalityScope({
    super.key,
    this.adaptTheme = false,
    required this.child,
  });

  final bool adaptTheme;
  final Widget child;

  @override
  State<InputModalityScope> createState() => _InputModalityScopeState();
}

class _InputModalityScopeState extends State<InputModalityScope> {
  // null: אין עדיין אירוע. הערך משתנה רק כשהסוג מתהפך, לא בכל תזוזה.
  final ValueNotifier<bool?> _lastIsMouse = ValueNotifier<bool?>(null);
  bool _tracking = false;

  void _onPointer(PointerEvent event) {
    if (event is! PointerDownEvent &&
        event is! PointerHoverEvent &&
        event is! PointerScrollEvent &&
        event is! PointerPanZoomStartEvent) {
      return;
    }
    _lastIsMouse.value = InputModality._lastPointerIsMouse =
        InputModality.isMouseKind(event.kind);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final nested =
        context.dependOnInheritedWidgetOfExactType<_InputModalityInherited>() !=
        null;
    if (nested == _tracking) {
      if (nested) {
        GestureBinding.instance.pointerRouter.removeGlobalRoute(_onPointer);
        _tracking = false;
      } else {
        GestureBinding.instance.pointerRouter.addGlobalRoute(_onPointer);
        _tracking = true;
      }
    }
  }

  @override
  void dispose() {
    if (_tracking) {
      GestureBinding.instance.pointerRouter.removeGlobalRoute(_onPointer);
      InputModality._lastPointerIsMouse = null;
    }
    _lastIsMouse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final nested =
        context.getInheritedWidgetOfExactType<_InputModalityInherited>() !=
        null;
    if (nested) return widget.child;
    Widget child = widget.child;
    if (widget.adaptTheme) child = _DesktopThemeWhenMouse(child: child);
    return _InputModalityInherited(notifier: _lastIsMouse, child: child);
  }
}

class _InputModalityInherited extends InheritedNotifier<ValueNotifier<bool?>> {
  const _InputModalityInherited({
    required ValueNotifier<bool?> super.notifier,
    required super.child,
  });
}

/// אנדרואיד/iOS עם עכבר אחרון: שטח מגע וצפיפות של ערכת מחשב.
class _DesktopThemeWhenMouse extends StatelessWidget {
  const _DesktopThemeWhenMouse({required this.child});

  final Widget child;

  static bool get _isMobile => switch (defaultTargetPlatform) {
    TargetPlatform.android || TargetPlatform.iOS => true,
    _ => false,
  };

  @override
  Widget build(BuildContext context) {
    final mouse = InputModality.lastPointerIsMouseOf(context) ?? false;
    if (!_isMobile) return child;
    final theme = Theme.of(context);
    return Theme(
      data: mouse
          ? theme.copyWith(
              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
              visualDensity: VisualDensity.compact,
            )
          : theme,
      child: child,
    );
  }
}
