import 'package:flutter/widgets.dart';

/// מסיר את סרגל הבחירה של Flutter כשהעמוד ([child]) יוצא מהמסך.
///
/// עמוד שנשמר חי מחוץ למסך מקבל מטריצת ציור אפס, ו־Flutter מחשב ממנה היסט
/// NaN לסרגל אם הוא נבנה מחדש שם. כשהעמוד חוזר, כל פריים זורק
/// "Matrix4 entries must be finite" והמסך קופא (issue #7959).
class OffscreenSelectionToolbarGuard extends StatefulWidget {
  const OffscreenSelectionToolbarGuard({
    super.key,
    required this.offscreen,
    required this.child,
  });

  final bool offscreen;
  final Widget child;

  @override
  State<OffscreenSelectionToolbarGuard> createState() =>
      _OffscreenSelectionToolbarGuardState();
}

class _OffscreenSelectionToolbarGuardState
    extends State<OffscreenSelectionToolbarGuard> {
  @override
  void didUpdateWidget(OffscreenSelectionToolbarGuard oldWidget) {
    super.didUpdateWidget(oldWidget);
    // הסרגל המוצג שייך לעמוד שיצא: בכל פעם מוצג רק סרגל אחד.
    if (widget.offscreen && !oldWidget.offscreen) {
      ContextMenuController.removeAny();
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
