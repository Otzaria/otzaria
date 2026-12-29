import 'package:flutter/widgets.dart';
import 'package:otzaria/core/windowing/app_window_keys.dart';

/// עוטף את תוכן החלון: התוכן נלכד דרך [AppWindowKeys.captureBoundary], ופס
/// הלכידה של דיווח התקלה מצויר מעליו ומחוץ ללכידה.
class AppReportCaptureHost extends StatelessWidget {
  const AppReportCaptureHost({
    super.key,
    required this.windowKeys,
    required this.child,
  });

  final AppWindowKeys windowKeys;
  final Widget child;

  void _onPointer(PointerEvent event, {required bool isDown}) {
    final tracker = windowKeys.capturePointerTracker;
    if (!tracker.active.value) return;
    final box =
        windowKeys.captureBoundary.currentContext?.findRenderObject()
            as RenderBox?;
    if (box == null || !box.hasSize) return;
    final local = box.globalToLocal(event.position);
    if (isDown) {
      tracker.recordDown(local, box.size);
    } else {
      tracker.recordHover(local, box.size);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        // התפריטים, ההשלמות ותפריטי ההקשר של התוכן נרשמים כאן ולא במשטח של
        // האפליקציה. לחיצה על פס הלכידה אינה עוברת דרך המשטח הזה, ולכן אינה
        // "לחיצה בחוץ" שסוגרת אותם לפני הצילום (#8453).
        TapRegionSurface(
          child: Listener(
            behavior: HitTestBehavior.translucent,
            onPointerHover: (event) => _onPointer(event, isDown: false),
            onPointerMove: (event) => _onPointer(event, isDown: false),
            onPointerDown: (event) => _onPointer(event, isDown: true),
            child: RepaintBoundary(
              key: windowKeys.captureBoundary,
              child: child,
            ),
          ),
        ),
        ValueListenableBuilder<Widget?>(
          valueListenable: windowKeys.captureOverlay,
          builder: (_, overlay, _) => overlay ?? const SizedBox.shrink(),
        ),
      ],
    );
  }
}
