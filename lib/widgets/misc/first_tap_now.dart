import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';

/// לחיצה ראשונה פועלת מיד, ולחיצה שנייה באותו מקום בתוך [kDoubleTapTimeout]
/// מפעילה את [onDoubleTap] במקומה; לחיצה שלישית בחלון הזה אינה עושה דבר.
///
/// מזהה לחיצה כפולה של Flutter מעכב כל לחיצה בודדת עד שחלף הזמן ללחיצה
/// שנייה (300 מ"ש בכל מחשב). כאן הלחיצה עצמה נשארת של הכרטיס (אדווה, פוקוס,
/// נגישות), ורק ההחלטה מה היא עושה עוברת דרך [builder].
class FirstTapNow extends StatefulWidget {
  const FirstTapNow({
    super.key,
    required this.onTap,
    required this.onDoubleTap,
    required this.builder,
  });

  final VoidCallback onTap;

  /// null — אין לחיצה כפולה, והכרטיס מקבל את [onTap] כמו שהוא.
  final VoidCallback? onDoubleTap;

  /// בונה את הכרטיס עם ה-onTap שעליו להפעיל בלחיצה.
  final Widget Function(VoidCallback onTap) builder;

  @override
  State<FirstTapNow> createState() => _FirstTapNowState();
}

class _FirstTapNowState extends State<FirstTapNow> {
  /// השחרור שה-onTap של הכרטיס מגיע ממנו: הלחיצה נקבעת באותו אירוע.
  PointerUpEvent? _up;
  ({PointerDeviceKind kind, Offset position, bool opened})? _previous;
  Timer? _window;

  void _onPointerUp(PointerUpEvent event) {
    _up = event;
    scheduleMicrotask(() => _up = null);
  }

  void _onTap() {
    final up = _up;
    final previous = _previous;
    _up = null;
    _window?.cancel();
    // הפעלה במקלדת או בנגישות אינה לחיצת עכבר: תמיד לחיצה בודדת.
    if (up == null) {
      _previous = null;
      widget.onTap();
      return;
    }
    final isSecond =
        previous != null &&
        previous.kind == up.kind &&
        (up.position - previous.position).distance <= kDoubleTapSlop;
    _previous = (
      kind: up.kind,
      position: up.position,
      opened: isSecond,
    );
    _window = Timer(kDoubleTapTimeout, () => _previous = null);
    if (!isSecond) {
      widget.onTap();
    } else if (!previous.opened) {
      widget.onDoubleTap!();
    }
  }

  @override
  void dispose() {
    _window?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      onPointerUp: _onPointerUp,
      child: widget.builder(widget.onDoubleTap == null ? widget.onTap : _onTap),
    );
  }
}
