import 'package:flutter/gestures.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

/// מחווה בלוח מגע שהתחילה אנכית בבירור. כל מתחרי הגלילה מוותרים עליה באותו
/// עדכון, כדי שהגלילה תזכה מיד ולא תבלע את תחילתה (#3975).
bool isVerticalTrackpadPan(Offset pan) =>
    pan.distance >= 6 && pan.dy.abs() > 2 * pan.dx.abs();

/// צביטת מגע שמנצחת גלילה כבר בשינוי קטן במרחק בין שתי אצבעות,
/// כל עוד השינוי גובר על התזוזה המשותפת שלהן (גלילה או החלקת כרטיסיות).
///
/// בלוח מגע הוא רק תופס את הזירה בצביטה מוקדמת, כדי שהגלילה לא תזוז איתה;
/// שינוי הגודל מגיע מ-[TrackpadPinchListener], שפועל גם אחרי שהגלילה זכתה.
class TouchPinchScaleRecognizer extends ScaleGestureRecognizer {
  TouchPinchScaleRecognizer({super.debugOwner});

  /// רעש scale של DirectManipulation בגלילה רגילה נשאר מתחת לסף.
  static const double trackpadScaleSlop = 0.001;

  bool _trackpadGesture = false;
  bool _trackpadScaled = false;
  Offset _trackpadPan = Offset.zero;

  @override
  void addAllowedPointerPanZoom(PointerPanZoomStartEvent event) {
    _trackpadGesture = true;
    _trackpadScaled = false;
    _trackpadPan = Offset.zero;
    super.addAllowedPointerPanZoom(event);
  }

  @override
  T? invokeCallback<T>(
    String name,
    RecognizerCallback<T> callback, {
    String Function()? debugReport,
  }) => _trackpadGesture
      ? null
      : super.invokeCallback(name, callback, debugReport: debugReport);

  final Map<int, Offset> _touches = {};
  double? _startSpan;
  Offset? _startCentroid;
  final Set<int> _movedSinceCheck = {};

  double get _span =>
      (_touches.values.first - _touches.values.elementAt(1)).distance;

  Offset get _centroid =>
      (_touches.values.first + _touches.values.elementAt(1)) / 2;

  void _resetStart() {
    final hasPair = _touches.length >= 2;
    _startSpan = hasPair ? _span : null;
    _startCentroid = hasPair ? _centroid : null;
    _movedSinceCheck.clear();
  }

  @override
  void addAllowedPointer(PointerDownEvent event) {
    _trackpadGesture = false;
    super.addAllowedPointer(event);
    if (event.kind != PointerDeviceKind.touch) return;
    _touches[event.pointer] = event.position;
    _resetStart();
  }

  @override
  void handleEvent(PointerEvent event) {
    super.handleEvent(event);
    if (event is PointerPanZoomUpdateEvent) {
      // DirectManipulation שולח רעש scale גם בגלילה; מסננים אותו לפני קבלת צביטה.
      if ((event.scale - 1).abs() > trackpadScaleSlop) {
        _trackpadScaled = true;
        resolve(GestureDisposition.accepted);
      } else {
        _trackpadPan += event.localPanDelta;
        if (!_trackpadScaled && isVerticalTrackpadPan(_trackpadPan)) {
          resolve(GestureDisposition.rejected);
        }
      }
    }
    if (!_touches.containsKey(event.pointer)) return;
    if (event is PointerMoveEvent) {
      _touches[event.pointer] = event.position;
      _movedSinceCheck.add(event.pointer);
      if (_movedSinceCheck.length >= _touches.length) {
        _checkPinch();
      } else {
        // אירועים של אותה אצבע יכולים להגיע יחד; ממתינים לפריים לפני הנחת אצבע נייחת.
        final start = _startCentroid;
        SchedulerBinding.instance.addPostFrameCallback((_) {
          if (identical(start, _startCentroid) && _movedSinceCheck.isNotEmpty) {
            _checkPinch();
          }
        });
        SchedulerBinding.instance.ensureVisualUpdate();
      }
    } else if (event is PointerUpEvent || event is PointerCancelEvent) {
      _touches.remove(event.pointer);
      _resetStart();
    }
  }

  void _checkPinch() {
    _movedSinceCheck.clear();
    final startSpan = _startSpan;
    if (startSpan == null) return;
    final spanChange = (_span - startSpan).abs();
    // אצבע נייחת ואחת זזה: השינוי כפול מתזוזת המרכז; תזוזה משותפת: פחות.
    if (spanChange > kTouchSlop / 2 &&
        spanChange > 1.5 * (_centroid - _startCentroid!).distance) {
      resolve(GestureDisposition.accepted);
    }
  }

  @override
  void rejectGesture(int pointer) {
    _touches.remove(pointer);
    _resetStart();
    super.rejectGesture(pointer);
  }

  @override
  void dispose() {
    _touches.clear();
    _resetStart();
    super.dispose();
  }

  @override
  void didStopTrackingLastPointer(int pointer) {
    _touches.clear();
    _resetStart();
    super.didStopTrackingLastPointer(pointer);
  }
}

/// צביטה בלוח מגע מחוץ לזירת המחוות, גם אחרי שהגלילה כבר זכתה בה.
/// [onUpdate] מקבל את היחס מתחילת המחווה, כמו במגע.
class TrackpadPinchListener extends StatefulWidget {
  const TrackpadPinchListener({
    super.key,
    required this.onStart,
    required this.onUpdate,
    required this.onEnd,
    required this.child,
  });

  /// סטייה שממנה מחווה נחשבת צביטה; רעש DirectManipulation קטן ממנה בהרבה.
  static const double pinchStartDeviation = 0.01;

  final VoidCallback onStart;
  final ValueChanged<double> onUpdate;
  final VoidCallback onEnd;
  final Widget child;

  @override
  State<TrackpadPinchListener> createState() => _TrackpadPinchListenerState();
}

class _TrackpadPinchListenerState extends State<TrackpadPinchListener> {
  int? _pointer;
  bool _pinching = false;

  @override
  Widget build(BuildContext context) {
    return Listener(
      onPointerPanZoomStart: (event) {
        _pointer = event.pointer;
        _pinching = false;
      },
      onPointerPanZoomUpdate: (event) {
        if (event.pointer != _pointer) return;
        if (!_pinching) {
          if ((event.scale - 1).abs() <=
              TrackpadPinchListener.pinchStartDeviation) {
            return;
          }
          _pinching = true;
          widget.onStart();
        }
        widget.onUpdate(event.scale);
      },
      onPointerPanZoomEnd: (event) {
        if (event.pointer != _pointer) return;
        _pointer = null;
        if (!_pinching) return;
        _pinching = false;
        widget.onEnd();
      },
      child: widget.child,
    );
  }
}
