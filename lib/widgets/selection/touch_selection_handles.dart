import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

/// ידיות בחירה ב-Windows שמוצגות רק כשהבחירה נפתחה באצבע;
/// בעכבר (למשל לחיצה ימנית) נשארת ההתנהגות של שולחן העבודה, בלי ידיות.
TextSelectionControls get windowsTouchSelectionControls {
  _TouchSelectionHandleControls._trackPointerKind();
  return _controls;
}

final _controls = _TouchSelectionHandleControls();

class _TouchSelectionHandleControls
    extends MaterialTextSelectionHandleControls {
  static PointerDeviceKind? _lastKind;
  static bool _tracking = false;

  static void _trackPointerKind() {
    if (_tracking) return;
    _tracking = true;
    GestureBinding.instance.pointerRouter.addGlobalRoute((event) {
      if (event is PointerDownEvent) _lastKind = event.kind;
    });
  }

  bool get _isTouch => _lastKind == PointerDeviceKind.touch;

  @override
  Widget buildHandle(
    BuildContext context,
    TextSelectionHandleType type,
    double textLineHeight, [
    VoidCallback? onTap,
  ]) => _isTouch
      ? super.buildHandle(context, type, textLineHeight, onTap)
      : const SizedBox.shrink();

  @override
  Size getHandleSize(double textLineHeight) =>
      _isTouch ? super.getHandleSize(textLineHeight) : Size.zero;
}
