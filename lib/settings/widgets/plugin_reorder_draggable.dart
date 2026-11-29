import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';

/// סידור תוספים באמצעות עכבר או לחיצה ארוכה במגע, גם במחשב מגע.
class PluginReorderDraggable extends Draggable<String> {
  const PluginReorderDraggable({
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
  ) => _PluginReorderRecognizer()..onStart = onStart;
}

class _PluginReorderRecognizer extends ImmediateMultiDragGestureRecognizer {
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
