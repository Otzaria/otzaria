import 'package:flutter/gestures.dart';
import 'package:otzaria/pdf_book/utils/trackpad_fling.dart';

/// מנתב pan לנעילת הציר החכמה, ומשאיר pinch במסלול המקורי של pdfrx.
/// [onPanZoomEvent] מאפשר להעביר גם מחווה שהופכת מ-pan ל-pinch בהמשכה.
class TrackpadPanRecognizer extends OneSequenceGestureRecognizer {
  TrackpadPanRecognizer({
    required this.onPanDelta,
    required this.onPanEnd,
    this.onPanZoomEvent,
    this.canPanHorizontally,
    super.debugOwner,
  }) : super(supportedDevices: {PointerDeviceKind.trackpad});

  /// תזוזת pan (בכיוון תנועת האצבעות) יחד עם מיקום המצביע הגלובלי.
  final void Function(Offset panDelta, Offset globalPosition) onPanDelta;

  /// סוף מחווה שנתבעה - כאן מאפסים את נעילת הציר. [velocity] היא מהירות
  /// האצבעות בהרמתן (פיקסלים לשנייה), או אפס כשהמחווה לא הסתיימה כגלילה.
  final void Function(Offset velocity) onPanEnd;

  /// מחווה שנתבעה כ-pan והופכת ל-pinch מועברת למסלול הזום המקורי.
  final void Function(PointerEvent event)? onPanZoomEvent;

  /// האם למסמך יש לאן לגלול לרוחב. כשלא - מחווה אופקית נמסרת
  /// הלאה, למעבר בין כרטיסיות.
  final bool Function()? canPanHorizontally;

  /// מרחק ה-pan המצטבר שממנו המחווה נתבעת בזירה. חייב להיות קטן מסף
  /// הקבלה של ScaleGestureRecognizer (pan slop, ~36px) כדי לנצח אותו.
  static const double _acceptDistance = 6.0;

  /// יחס אופקי/אנכי מינימלי כדי לוותר על המחווה לטובת מעבר בין כרטיסיות.
  static const double _horizontalSwipeRatio = 1.5;

  /// מרחק מינימלי להכרעת דחייה אופקית (קטן מ-kTouchSlop=18 כדי שמעבר הטאבים יזכה).
  static const double _horizontalRejectDistance = 12.0;

  /// סטיית scale שממנה המחווה מסווגת כ-pinch ונמסרת ל-pdfrx. גם בגלילה
  /// רגילה ה-scale מרוצד סביב 1 (DirectManipulation ב-Windows, #7887).
  static const double _pinchScaleDeviation = 0.015;

  static bool _isPinch(PointerPanZoomUpdateEvent event) =>
      (event.scale - 1.0).abs() > _pinchScaleDeviation;

  /// [VelocityTracker] דורש 3 דגימות ברווחים של עד 40ms. בלוחות מגע מסוימים
  /// מגיעים רק 1–3 עדכונים לאורך יותר מ־100ms.
  static const int _sparseUpdateCount = 3;
  static const Duration _sparseGestureMaxDuration = Duration(milliseconds: 300);
  static const Duration _sparseGestureMinDuration = Duration(milliseconds: 16);
  // אופק הדגימות של VelocityTracker, ביחס להרמה במקום לעדכון האחרון.
  static const Duration _sparseUpdateMaxAge = Duration(milliseconds: 100);

  _PanClaim _claim = _PanClaim.undecided;
  int? _pointer;
  Offset _pendingPan = Offset.zero;
  PointerPanZoomUpdateEvent? _lastUpdate;
  Duration _startTime = Duration.zero;
  int _updateCount = 0;
  Offset _scaleOriginPan = Offset.zero;
  double _rotationOrigin = 0;
  VelocityTracker _velocity = VelocityTracker.withKind(
    PointerDeviceKind.trackpad,
  );

  @override
  void addAllowedPointerPanZoom(PointerPanZoomStartEvent event) {
    final previous = _pointer;
    if (previous != null) {
      handleEvent(
        _claim == _PanClaim.scaling
            ? PointerPanZoomEndEvent(pointer: previous)
            : PointerCancelEvent(pointer: previous),
      );
    }
    super.addAllowedPointerPanZoom(event);
    startTrackingPointer(event.pointer, event.transform);
    _pointer = event.pointer;
    _claim = _PanClaim.undecided;
    _pendingPan = Offset.zero;
    _lastUpdate = null;
    _startTime = event.timeStamp;
    _updateCount = 0;
    _velocity = VelocityTracker.withKind(PointerDeviceKind.trackpad);
  }

  @override
  void handleEvent(PointerEvent event) {
    if (event is PointerPanZoomUpdateEvent) {
      _velocity.addPosition(event.timeStamp, event.pan);
      _updateCount++;
      switch (_claim) {
        case _PanClaim.rejected:
          return;
        case _PanClaim.scaling:
          _forwardScale(event);
          return;
        case _PanClaim.undecided:
          if (_isPinch(event)) {
            // pinch - משאירים ל-pdfrx לטפל בזום.
            _claim = _PanClaim.rejected;
            resolve(GestureDisposition.rejected);
            return;
          }
          _pendingPan += event.panDelta;
          if (_pendingPan.distance < _acceptDistance) {
            return;
          }
          final isHorizontalDominant =
              _pendingPan.dx.abs() >
              _pendingPan.dy.abs() * _horizontalSwipeRatio;
          if (isHorizontalDominant && !(canPanHorizontally?.call() ?? true)) {
            if (_pendingPan.distance < _horizontalRejectDistance) {
              return;
            }
            _claim = _PanClaim.rejected;
            resolve(GestureDisposition.rejected);
            return;
          }
          _claim = _PanClaim.accepted;
          resolve(GestureDisposition.accepted);
          // מפצים על התזוזה שנצברה עד התביעה כדי לא "לבלוע" את תחילת המחווה.
          onPanDelta(_pendingPan, event.position);
        case _PanClaim.accepted:
          if (_beginScaleIfNeeded(event)) return;
          onPanDelta(event.panDelta, event.position);
      }
      _lastUpdate = event;
    } else if (event is PointerPanZoomEndEvent || event is PointerCancelEvent) {
      final claim = _claim;
      _claim = _PanClaim.rejected;
      if (claim == _PanClaim.scaling) onPanZoomEvent?.call(event);
      if (claim == _PanClaim.accepted || claim == _PanClaim.scaling) {
        onPanEnd(
          claim == _PanClaim.accepted && event is PointerPanZoomEndEvent
              ? _liftVelocity(event.timeStamp)
              : Offset.zero,
        );
      }
      stopTrackingPointer(event.pointer);
    }
  }

  Offset _liftVelocity(Duration endTime) {
    var velocity = _velocity.getVelocity();
    final elapsed = endTime - _startTime;
    final lastUpdate = _lastUpdate;
    if (_updateCount <= _sparseUpdateCount &&
        elapsed <= _sparseGestureMaxDuration &&
        lastUpdate != null &&
        endTime >= lastUpdate.timeStamp &&
        endTime - lastUpdate.timeStamp <= _sparseUpdateMaxAge) {
      final pan = lastUpdate.pan;
      if (velocity == Velocity.zero) {
        final window = elapsed < _sparseGestureMinDuration
            ? _sparseGestureMinDuration
            : elapsed;
        final delta = lastUpdate.panDelta;
        final continuingPan = Offset(
          pan.dx * delta.dx > 0 ? pan.dx : 0,
          pan.dy * delta.dy > 0 ? pan.dy : 0,
        );
        velocity = Velocity(
          pixelsPerSecond:
              continuingPan *
              (Duration.microsecondsPerSecond / window.inMicroseconds),
        );
      }
      velocity = Velocity(
        pixelsPerSecond: TrackpadFling.limitVelocity(
          velocity.pixelsPerSecond,
          pan,
        ),
      );
    }
    return velocity.clampMagnitude(0, kMaxFlingVelocity).pixelsPerSecond;
  }

  bool _beginScaleIfNeeded(PointerPanZoomUpdateEvent event) {
    if (onPanZoomEvent == null || !_isPinch(event)) return false;
    final previous = _lastUpdate;
    _scaleOriginPan = previous?.pan ?? Offset.zero;
    _rotationOrigin = previous?.rotation ?? 0;
    _claim = _PanClaim.scaling;
    onPanZoomEvent!(
      PointerPanZoomStartEvent(
        viewId: event.viewId,
        timeStamp: event.timeStamp,
        pointer: event.pointer,
        device: event.device,
        // הסמן לא זז במחוות לוח מגע - הזום מעוגן אליו ולא לסכום ה-pan שקדם.
        position: event.position,
      ),
    );
    if (_claim == _PanClaim.scaling) _forwardScale(event);
    return true;
  }

  void _forwardScale(PointerPanZoomUpdateEvent event) {
    _lastUpdate = event;
    onPanZoomEvent!(
      PointerPanZoomUpdateEvent(
        viewId: event.viewId,
        timeStamp: event.timeStamp,
        pointer: event.pointer,
        device: event.device,
        position: event.position,
        pan: event.pan - _scaleOriginPan,
        panDelta: event.panDelta,
        scale: event.scale,
        rotation: event.rotation - _rotationOrigin,
      ),
    );
  }

  @override
  void dispose() {
    final claim = _claim;
    _claim = _PanClaim.rejected;
    if (claim == _PanClaim.scaling) {
      final last = _lastUpdate;
      onPanZoomEvent?.call(
        PointerPanZoomEndEvent(
          pointer: last?.pointer ?? 0,
          viewId: last?.viewId ?? 0,
          device: last?.device ?? 0,
          position: last?.position ?? Offset.zero,
        ),
      );
    }
    if (claim == _PanClaim.accepted || claim == _PanClaim.scaling) {
      onPanEnd(Offset.zero);
    }
    super.dispose();
  }

  @override
  void rejectGesture(int pointer) {
    _claim = _PanClaim.rejected;
  }

  @override
  void didStopTrackingLastPointer(int pointer) {
    if (_claim != _PanClaim.accepted && _claim != _PanClaim.scaling) {
      resolve(GestureDisposition.rejected);
    }
    _claim = _PanClaim.undecided;
    _pendingPan = Offset.zero;
    _lastUpdate = null;
    _pointer = null;
  }

  @override
  String get debugDescription => 'trackpad pan (pdf axis lock)';
}

/// הכרעת הזירה עבור המחווה הנוכחית - ערך יחיד, בלי צירופי מצב לא-חוקיים.
enum _PanClaim { undecided, accepted, scaling, rejected }
