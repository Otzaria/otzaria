import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

/// ידיות Windows שנפתחות בבחירה באצבע באזור הבחירה הזה.
class WindowsTouchSelectionControls
    extends MaterialTextSelectionHandleControls {
  bool _isTouch = false;

  /// מחזיר true אם לחיצה ממכשיר אחר מחייבת להסתיר ידיות שכבר נבנו.
  bool handlePointerDown(PointerDownEvent event) {
    final wasTouch = _isTouch;
    _isTouch = event.kind == PointerDeviceKind.touch;
    return wasTouch && !_isTouch;
  }

  @override
  Widget buildHandle(
    BuildContext context,
    TextSelectionHandleType type,
    double textHeight, [
    VoidCallback? onTap,
  ]) => _isTouch
      ? super.buildHandle(context, type, textHeight, onTap)
      : const SizedBox.shrink();

  @override
  Size getHandleSize(double textLineHeight) =>
      _isTouch ? super.getHandleSize(textLineHeight) : Size.zero;
}
