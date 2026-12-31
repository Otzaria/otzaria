import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';

/// גרירה לסידור שורות: בעכבר מיד, ובמגע בלחיצה ארוכה, כדי שהגלילה תישאר.
class ReorderDraggable<T extends Object> extends Draggable<T> {
  const ReorderDraggable({
    super.key,
    required super.data,
    required super.feedback,
    required super.child,
  }) : super(
         dragAnchorStrategy: pointerDragAnchorStrategy,
         maxSimultaneousDrags: 1,
       );

  @override
  MultiDragGestureRecognizer createRecognizer(
    GestureMultiDragStartCallback onStart,
  ) => _ReorderRecognizer()..onStart = onStart;
}

class _ReorderRecognizer extends ImmediateMultiDragGestureRecognizer {
  final _touchRecognizer = DelayedMultiDragGestureRecognizer();

  @override
  MultiDragPointerState createNewPointerState(PointerDownEvent event) {
    // סוג המצביע, ולא מערכת ההפעלה, קובע אם צריך להשאיר את המחווה לגלילה.
    if (event.kind == PointerDeviceKind.touch) {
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
