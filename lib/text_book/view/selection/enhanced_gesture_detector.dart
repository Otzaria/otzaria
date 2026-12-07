import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// מבדיל לחיצה רגילה, בחירה בגרירה ולחיצות מרובות בלי להתחרות בבחירת הטקסט.
class EnhancedGestureDetector extends StatefulWidget {
  final Widget child;
  final VoidCallback? onSingleTap;
  final VoidCallback? onDoubleTap;
  final VoidCallback? onShiftClick;
  final VoidCallback? onCtrlClick;
  final GestureTapDownCallback? onSecondaryTapDown;
  final VoidCallback? onDragSelectionStart;
  final HitTestBehavior? behavior;

  /// תחום לחיצות משותף לקורא; ברירת המחדל היא רשימת הגלילה הקרובה.
  final Object? coordinationGroup;

  const EnhancedGestureDetector({
    super.key,
    required this.child,
    this.onSingleTap,
    this.onDoubleTap,
    this.onShiftClick,
    this.onCtrlClick,
    this.onSecondaryTapDown,
    this.onDragSelectionStart,
    this.behavior,
    this.coordinationGroup,
  });

  /// מבטל לחיצה ממתינה בקורא; אותו pointer נשמר עבור לחיצה כפולה ומשולשת.
  static void cancelPendingTap(Object group, {int? exceptPointer}) {
    final pending = _EnhancedGestureDetectorState._pendingTaps[group];
    if (pending != null &&
        (exceptPointer == null || pending._tapPointer != exceptPointer)) {
      pending._cancelPendingTap();
    }
  }

  @override
  State<EnhancedGestureDetector> createState() =>
      _EnhancedGestureDetectorState();
}

class _EnhancedGestureDetectorState extends State<EnhancedGestureDetector> {
  Offset? _tapDownPosition;
  double _mouseDragDistance = 0;
  int? _tapDownButtons;
  static final _pendingTaps = Expando<_EnhancedGestureDetectorState>();
  ScrollPosition? _scrollPosition;
  Object? _pendingGroup;
  int? _tapPointer;
  Object? get _coordinationGroup => widget.coordinationGroup ?? _scrollPosition;
  Timer? _tapTimer;
  Timer? _longPressTimer;
  int _tapCount = 0;
  static const int _multiTapTimeout = 300; // זמן מקסימלי בין לחיצות רצופות
  static const double _dragThreshold = 5.0;

  // בחירת עכבר ב-SelectableRegion מתחילה לפי סף המצביע המדויק של Flutter.
  static double _pointerDragThreshold(PointerDeviceKind kind) =>
      kind == PointerDeviceKind.mouse ? kPrecisePointerPanSlop : _dragThreshold;

  static Offset _pointerPosition(PointerEvent event) =>
      event.kind == PointerDeviceKind.mouse
      ? event.position
      : event.localPosition;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final position = Scrollable.maybeOf(context)?.position;
    if (position != _scrollPosition) {
      _cancelPendingTap();
      _scrollPosition = position;
    }
  }

  @override
  void didUpdateWidget(EnhancedGestureDetector oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.coordinationGroup, widget.coordinationGroup)) {
      _cancelPendingTap();
    }
  }

  void _cancelPendingTap() {
    _longPressTimer?.cancel();
    _longPressTimer = null;
    _tapTimer?.cancel();
    _tapTimer = null;
    _tapCount = 0;
    _tapDownPosition = null;
    _mouseDragDistance = 0;
    _tapDownButtons = null;
    _tapPointer = null;
    final position = _scrollPosition;
    position?.removeListener(_cancelPendingTap);
    final group = _pendingGroup;
    if (group != null && identical(_pendingTaps[group], this)) {
      _pendingTaps[group] = null;
    }
    _pendingGroup = null;
  }

  void _scheduleTapTimeout() {
    _tapTimer?.cancel();
    final position = _scrollPosition;
    final box = context.findRenderObject();
    final origin = box is RenderBox && box.hasSize
        ? box.localToGlobal(Offset.zero)
        : null;
    position?.removeListener(_cancelPendingTap);
    _pendingGroup = _coordinationGroup;
    if (_pendingGroup != null) _pendingTaps[_pendingGroup!] = this;
    position?.addListener(_cancelPendingTap);
    _tapTimer = Timer(const Duration(milliseconds: _multiTapTimeout), () {
      final single =
          _tapCount == 1 &&
          mounted &&
          (box is! RenderBox ||
              origin == null ||
              (box.attached &&
                  (box.localToGlobal(Offset.zero) - origin).distance <=
                      _dragThreshold));
      _cancelPendingTap();
      if (single && mounted) widget.onSingleTap?.call();
    });
  }

  @override
  void deactivate() {
    _cancelPendingTap();
    super.deactivate();
  }

  @override
  void dispose() {
    _cancelPendingTap();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      behavior: widget.behavior ?? HitTestBehavior.translucent,
      onPointerDown: _handlePointerDown,
      onPointerUp: _handlePointerUp,
      onPointerMove: _handlePointerMove,
      onPointerCancel: (event) {
        if (event.pointer == _tapPointer) _cancelPendingTap();
      },
      onPointerSignal: (_) => _cancelPendingTap(),
      child: widget.child,
    );
  }

  void _handlePointerDown(PointerDownEvent event) {
    _longPressTimer?.cancel();
    _longPressTimer = null;
    final group = _coordinationGroup;
    if (group != null) {
      final previous = _pendingTaps[group];
      if (!identical(previous, this)) previous?._cancelPendingTap();
    }
    if (event.buttons != kPrimaryMouseButton) _cancelPendingTap();
    _tapPointer = event.pointer;
    _tapDownPosition = _pointerPosition(event);
    _mouseDragDistance = 0;
    _tapDownButtons = event.buttons;

    // בחירה בהחזקה אינה לחיצה על הפסקה כשמשחררים את האצבע או העט.
    if (event.buttons == kPrimaryMouseButton &&
        (event.kind == PointerDeviceKind.touch ||
            event.kind == PointerDeviceKind.stylus ||
            event.kind == PointerDeviceKind.invertedStylus)) {
      _longPressTimer = Timer(kLongPressTimeout, _cancelPendingTap);
    }

    if (event.buttons == kSecondaryMouseButton) {
      widget.onSecondaryTapDown?.call(
        TapDownDetails(
          globalPosition: event.position,
          localPosition: event.localPosition,
        ),
      );
    }
  }

  void _handlePointerMove(PointerMoveEvent event) {
    if (event.pointer != _tapPointer) return;
    if (_tapDownPosition != null && _tapDownButtons == kPrimaryMouseButton) {
      final double distance;
      if (event.kind == PointerDeviceKind.mouse) {
        // TapAndPanGestureRecognizer סוכם את תנועת העכבר גם כשהיא משנה כיוון.
        _mouseDragDistance += event.delta.distance;
        distance = _mouseDragDistance;
      } else {
        distance = (event.localPosition - _tapDownPosition!).distance;
      }
      if (distance > _pointerDragThreshold(event.kind)) {
        widget.onDragSelectionStart?.call();
        _cancelPendingTap();
      }
    }
  }

  void _handlePointerUp(PointerUpEvent event) {
    if (event.pointer != _tapPointer) return;
    _longPressTimer?.cancel();
    _longPressTimer = null;
    if (_tapDownButtons != kPrimaryMouseButton) {
      _cancelPendingTap();
      return;
    }

    if (_tapDownPosition == null) {
      return;
    }

    final distance = (_pointerPosition(event) - _tapDownPosition!).distance;
    if (distance > _pointerDragThreshold(event.kind)) {
      _cancelPendingTap();
      return;
    }

    final isShiftPressed = HardwareKeyboard.instance.isShiftPressed;

    if (isShiftPressed) {
      _cancelPendingTap();
      widget.onShiftClick?.call();
      return;
    }

    // Ctrl (או Cmd ב-macOS) + לחיצה → הוספת/הסרת קטע מבחירה מרובה.
    final isCtrlPressed =
        HardwareKeyboard.instance.isControlPressed ||
        HardwareKeyboard.instance.isMetaPressed;

    if (isCtrlPressed && widget.onCtrlClick != null) {
      _cancelPendingTap();
      widget.onCtrlClick!.call();
      return;
    }

    if (!(_tapTimer?.isActive ?? false)) _tapCount = 0;
    _tapCount++;
    if (_tapCount >= 3) {
      _cancelPendingTap();
      return;
    }
    _scheduleTapTimeout();
    if (_tapCount == 2) widget.onDoubleTap?.call();

    _tapDownPosition = null;
    _mouseDragDistance = 0;
    _tapDownButtons = null;
  }
}
