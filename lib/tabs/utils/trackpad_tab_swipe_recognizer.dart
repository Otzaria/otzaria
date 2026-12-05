import 'package:flutter/gestures.dart';
import 'package:otzaria/widgets/misc/touch_pinch_scale_recognizer.dart';

/// מחווה בלוח מגע שהתחילה אנכית ולכן אינה מעבר טאב. ההחלקה והחוסם האנכי
/// מוותרים עליה באותו עדכון, כדי שהגלילה תזכה מיד ולא תבלע את תחילתה (#3975).
bool isVerticalTrackpadPan(Offset pan) =>
    pan.distance >= 3 && pan.dy.abs() > pan.dx.abs();

/// החלקה בין כרטיסיות בלוח מגע, שזוכרת גם את התזוזה האנכית של המחווה.
class TrackpadTabSwipeRecognizer extends HorizontalDragGestureRecognizer {
  TrackpadTabSwipeRecognizer({super.debugOwner})
    : super(supportedDevices: const {PointerDeviceKind.trackpad});

  static const double axisDominanceRatio = 1.5;

  /// התזוזה המצטברת של המחווה האחרונה בשני הצירים.
  Offset get pan => _pan;
  Offset _pan = Offset.zero;
  bool _accepted = false;

  /// מבטל מעבר טאב כשקנה המידה משתנה אחרי הזכייה בזירת המחוות.
  void Function()? onPinchAfterAcceptance;

  @override
  void addAllowedPointerPanZoom(PointerPanZoomStartEvent event) {
    _pan = Offset.zero;
    _accepted = false;
    super.addAllowedPointerPanZoom(event);
  }

  @override
  bool hasSufficientGlobalDistanceToAccept(
    PointerDeviceKind pointerDeviceKind,
    double? deviceTouchSlop,
  ) {
    if (!super.hasSufficientGlobalDistanceToAccept(
      pointerDeviceKind,
      deviceTouchSlop,
    )) {
      return false;
    }
    return _pan.dx.abs() > axisDominanceRatio * _pan.dy.abs();
  }

  @override
  void handleEvent(PointerEvent event) {
    if (event is PointerPanZoomUpdateEvent) {
      // צביטה שייכת לתוכן גם כשמרכזה זז לרוחב (#3972).
      if ((event.scale - 1).abs() >
          TouchPinchScaleRecognizer.trackpadScaleSlop) {
        if (_accepted) {
          onPinchAfterAcceptance?.call();
        } else {
          resolve(GestureDisposition.rejected);
        }
        return;
      }
      // localPan כולל גם את הזזת הרכיב; דלתאות שומרות רק את התנועה.
      _pan += event.localPanDelta;
      if (!_accepted && isVerticalTrackpadPan(_pan)) {
        resolve(GestureDisposition.rejected);
        return;
      }
    }
    super.handleEvent(event);
  }

  @override
  void acceptGesture(int pointer) {
    _accepted = true;
    super.acceptGesture(pointer);
  }

  @override
  String get debugDescription => 'trackpad tab swipe';
}
