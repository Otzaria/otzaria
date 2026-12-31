import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';

/// גרירה לסידור שורות: בעכבר מיד, ובמגע בלחיצה ארוכה, כדי שהגלילה תישאר.
///
/// עם [onMenu] הלחיצה הארוכה במגע שייכת לגרירה (כמו ברצועת הכרטיסיות):
/// תזוזה אחריה גוררת, ושחרור במקום קורא ל-[onMenu] במקום תפריט ההקשר.
class ReorderDraggable<T extends Object> extends Draggable<T> {
  const ReorderDraggable({
    super.key,
    required super.data,
    required super.feedback,
    required super.child,
    this.onMenu,
  }) : super(
         dragAnchorStrategy: pointerDragAnchorStrategy,
         maxSimultaneousDrags: 1,
       );

  final ValueChanged<Offset>? onMenu;

  @override
  MultiDragGestureRecognizer createRecognizer(
    GestureMultiDragStartCallback onStart,
  ) {
    final recognizer = _ReorderRecognizer();
    final onMenu = this.onMenu;
    recognizer.onStart = (position) => onMenu == null || !recognizer.touch
        ? onStart(position)
        : _HeldPress(
            origin: position,
            slop: computeHitSlop(
              PointerDeviceKind.touch,
              recognizer.gestureSettings,
            ),
            onStart: onStart,
            onMenu: onMenu,
          );
    return recognizer;
  }
}

class _ReorderRecognizer extends ImmediateMultiDragGestureRecognizer {
  final _touchRecognizer = DelayedMultiDragGestureRecognizer();
  bool touch = false;

  @override
  MultiDragPointerState createNewPointerState(PointerDownEvent event) {
    // סוג המצביע, ולא מערכת ההפעלה, קובע אם צריך להשאיר את המחווה לגלילה.
    touch = event.kind == PointerDeviceKind.touch;
    if (touch) {
      _touchRecognizer.gestureSettings = gestureSettings;
      return _touchRecognizer.createNewPointerState(event);
    }
    return super.createNewPointerState(event);
  }

  @override
  void dispose() {
    _touchRecognizer.dispose();
    super.dispose();
  }
}

/// אחרי לחיצה ארוכה: הגרירה מתחילה רק בתזוזה מעבר לסף; שחרור במקום = תפריט.
class _HeldPress extends Drag {
  _HeldPress({
    required this.origin,
    required this.slop,
    required this.onStart,
    required this.onMenu,
  });

  final Offset origin;
  final double slop;
  final GestureMultiDragStartCallback onStart;
  final ValueChanged<Offset> onMenu;
  Offset _pendingDelta = Offset.zero;
  Drag? _drag;
  bool _moved = false;

  @override
  void update(DragUpdateDetails details) {
    if (!_moved) {
      _pendingDelta += details.delta;
      if (_pendingDelta.distance <= slop) return;
      _moved = true;
      _drag = onStart(origin);
      details = DragUpdateDetails(
        sourceTimeStamp: details.sourceTimeStamp,
        globalPosition: origin + _pendingDelta,
        delta: _pendingDelta,
      );
    }
    _drag?.update(details);
  }

  @override
  void end(DragEndDetails details) {
    if (_moved) {
      _drag?.end(details);
    } else {
      onMenu(origin + _pendingDelta);
    }
  }

  @override
  void cancel() => _drag?.cancel();
}
