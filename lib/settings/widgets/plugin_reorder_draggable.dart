import 'package:otzaria/widgets/lists/reorder_draggable.dart';

/// סידור תוספים באמצעות עכבר או לחיצה ארוכה במגע, גם במחשב מגע.
class PluginReorderDraggable extends ReorderDraggable<String> {
  const PluginReorderDraggable({
    super.key,
    required super.data,
    required super.feedback,
    required super.child,
  });
}
