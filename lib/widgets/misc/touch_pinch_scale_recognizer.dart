import 'package:flutter/gestures.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

/// מחווה בלוח מגע שהתחילה אנכית בבירור. כל מתחרי הגלילה מוותרים עליה באותו
/// עדכון, כדי שהגלילה תזכה מיד ולא תבלע את תחילתה (#3975).
bool isVerticalTrackpadPan(Offset pan) =>
    pan.distance >= 6 && pan.dy.abs() > 2 * pan.dx.abs();

/// צביטת מגע שמנצחת גלילה כבר בשינוי קטן במרחק בין שתי אצבעות,
/// כל עוד השינוי גובר על התזוזה המשותפת שלהן (גלילה או החלקת כרטיסיות).
class TouchPinchScaleRecognizer extends ScaleGestureRecognizer {
  TouchPinchScaleRecognizer({super.debugOwner});

  /// סף משותף להבחנה בין צביטה לרעש scale בגלילה בלוח מגע.
  static const double trackpadScaleSlop = 0.001;

  @override
  bool isPointerPanZoomAllowed(PointerPanZoomStartEvent event) => false;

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
    super.addAllowedPointer(event);
    if (event.kind != PointerDeviceKind.touch) return;
    _touches[event.pointer] = event.position;
    _resetStart();
  }

  @override
  void handleEvent(PointerEvent event) {
    super.handleEvent(event);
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

/// תופס את הזירה בצביטה מוקדמת בלוח מגע ומזהה צביטה גם אחרי זכיית הגלילה.
/// [onUpdate] מקבל את היחס מתחילת המחווה, כמו במגע.
class TrackpadPinchListener extends StatefulWidget {
  const TrackpadPinchListener({
    super.key,
    required this.onStart,
    required this.onUpdate,
    required this.onEnd,
    required this.child,
  });

  final VoidCallback onStart;
  final ValueChanged<double> onUpdate;
  final VoidCallback onEnd;
  final Widget child;

  @override
  State<TrackpadPinchListener> createState() => _TrackpadPinchListenerState();
}

class _TrackpadPinchListenerState extends State<TrackpadPinchListener>
    implements GestureArenaMember {
  int? _pointer;
  GestureArenaEntry? _entry;
  final _touchPointers = <int>{};
  Offset _pan = Offset.zero;
  bool _pinching = false;

  void _start(PointerPanZoomStartEvent event) {
    _clearPointer();
    _pointer = event.pointer;
    _pan = Offset.zero;
    _pinching = false;
    _entry = GestureBinding.instance.gestureArena.add(event.pointer, this);
  }

  void _update(PointerPanZoomUpdateEvent event) {
    if (event.pointer != _pointer) return;
    if (!_pinching) {
      if ((event.scale - 1).abs() <=
          TouchPinchScaleRecognizer.trackpadScaleSlop) {
        final entry = _entry;
        if (entry != null) {
          _pan += event.localPanDelta;
          // זכייה מוקדמת בגלילה תופסת גם אצבעות שממתינות לצביטת מסך.
          if (_touchPointers.isEmpty && isVerticalTrackpadPan(_pan)) {
            entry.resolve(GestureDisposition.rejected);
          }
        }
        return;
      }

      // ה-Listener רץ לפני מזהי הגרירה, גם כשהעדכון הראשון גדול.
      _entry?.resolve(GestureDisposition.accepted);
      _pinching = true;
      widget.onStart();
    }
    widget.onUpdate(event.scale);
  }

  void _end(PointerEvent event) {
    if (event.pointer != _pointer) return;
    _clearPointer();
    if (_pinching) {
      _pinching = false;
      widget.onEnd();
    }
  }

  void _clearPointer() {
    final entry = _entry;
    _entry = null;
    _pointer = null;
    entry?.resolve(GestureDisposition.rejected);
  }

  @override
  void acceptGesture(int pointer) {
    if (pointer == _pointer) _entry = null;
  }

  @override
  void rejectGesture(int pointer) => acceptGesture(pointer);

  @override
  void dispose() {
    _clearPointer();
    _touchPointers.clear();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      onPointerPanZoomStart: _start,
      onPointerPanZoomUpdate: _update,
      onPointerPanZoomEnd: _end,
      onPointerDown: (event) {
        if (event.kind == PointerDeviceKind.touch) {
          _touchPointers.add(event.pointer);
        }
      },
      onPointerUp: (event) => _touchPointers.remove(event.pointer),
      onPointerCancel: (event) {
        _touchPointers.remove(event.pointer);
        _end(event);
      },
      child: widget.child,
    );
  }
}
