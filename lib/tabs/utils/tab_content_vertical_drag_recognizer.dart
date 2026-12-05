import 'package:flutter/gestures.dart';
import 'package:otzaria/tabs/utils/trackpad_tab_swipe_recognizer.dart';
import 'package:otzaria/widgets/misc/touch_pinch_scale_recognizer.dart';

/// מונע מעבר טאב בגלילה אנכית, בלי לתפוס את גלילת ה-PDF במגע.
class TabContentVerticalDragRecognizer extends VerticalDragGestureRecognizer {
  TabContentVerticalDragRecognizer({this.contentIsWebView = _never})
    : super(
        supportedDevices: const {
          PointerDeviceKind.trackpad,
          PointerDeviceKind.touch,
        },
      );

  /// האם התוכן שמתחת הוא WebView, שאין בו מזהה גלילה של Flutter.
  final bool Function() contentIsWebView;

  static bool _never() => false;

  Offset _trackpadPan = Offset.zero;
  bool _trackpadScaled = false;

  @override
  void addAllowedPointerPanZoom(PointerPanZoomStartEvent event) {
    _trackpadPan = Offset.zero;
    _trackpadScaled = false;
    super.addAllowedPointerPanZoom(event);
  }

  @override
  void handleEvent(PointerEvent event) {
    if (event is PointerPanZoomUpdateEvent) {
      _trackpadPan += event.localPanDelta;
      if ((event.scale - 1).abs() >
          TouchPinchScaleRecognizer.trackpadScaleSlop) {
        _trackpadScaled = true;
      }
      // ההחלקה מוותרת באותו עדכון; בצביטה נשארים כדי שהגלילה לא תזכה בסחיפה.
      if (!_trackpadScaled && isVerticalTrackpadPan(_trackpadPan)) {
        resolve(GestureDisposition.rejected);
        return;
      }
    }
    super.handleEvent(event);
  }

  @override
  bool hasSufficientGlobalDistanceToAccept(
    PointerDeviceKind pointerDeviceKind,
    double? deviceTouchSlop,
  ) =>
      globalDistanceMoved.abs() >
      (pointerDeviceKind == PointerDeviceKind.touch && !contentIsWebView()
          // במגע הגלילה של pdfrx צריכה לזכות לפני הבולען האנכי. מעל WebView
          // סף כזה מפסיד להחלקה האופקית (kTouchSlop) בכל סטייה קטנה.
          ? kPanSlop * 2
          : computeHitSlop(pointerDeviceKind, gestureSettings));
}
