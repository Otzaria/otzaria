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
    this.waitIf,
  });

  final VoidCallback onTap;

  /// null — אין לחיצה כפולה, והכרטיס מקבל את [onTap] כמו שהוא.
  final VoidCallback? onDoubleTap;

  /// כשמחזיר true בלחיצה הראשונה, היא ממתינה כמו במזהה לחיצה כפולה: [onTap]
  /// אחרי [kDoubleTapTimeout], או [onDoubleTap] בלבד אם באה לחיצה שנייה.
  final bool Function()? waitIf;

  /// בונה את הכרטיס עם ה-onTap שעליו להפעיל בלחיצה.
  final Widget Function(VoidCallback onTap) builder;

  @override
  State<FirstTapNow> createState() => _FirstTapNowState();
}

class _FirstTapNowState extends State<FirstTapNow> {
  /// השחרור שה-onTap של הכרטיס מגיע ממנו: הלחיצה נקבעת באותו אירוע.
  PointerUpEvent? _up;
  ({PointerDeviceKind kind, Offset position, bool opened, bool waits})?
  _previous;

  /// חלון הלחיצה השנייה; בלחיצה ממתינה הוא גם מפעיל אותה בסופו.
  Timer? _window;

  /// כל עוד לחיצה ממתינה, גם הלחיצות שאחריה (בכרטיסים אחרים) ממתינות, כדי
  /// שיפעלו בסדר שבו נלחצו.
  static int _waitingCount = 0;
  bool _waiting = false;

  void _setWaiting(bool waiting) {
    if (waiting == _waiting) return;
    _waiting = waiting;
    _waitingCount += waiting ? 1 : -1;
  }

  /// כמו ב-DoubleTapGestureRecognizer: לחיצה שנייה לפני [kDoubleTapMinTime]
  /// (כפתור עכבר "קופץ") אינה לחיצה כפולה.
  Timer? _minTime;

  void _onPointerUp(PointerUpEvent event) {
    _up = event;
    scheduleMicrotask(() => _up = null);
  }

  void _onTap() {
    final up = _up;
    final previous = _previous;
    _up = null;
    _previous = null;
    _window?.cancel();
    _setWaiting(false);
    final isSecond =
        up != null &&
        previous != null &&
        previous.kind == up.kind &&
        (up.position - previous.position).distance <= kDoubleTapSlop &&
        !(_minTime?.isActive ?? false);
    if (isSecond && previous.waits) {
      widget.onDoubleTap!();
      return;
    }
    // לחיצה ממתינה שלא נעשתה כפולה היא לחיצה בודדת.
    if (previous != null && previous.waits) widget.onTap();
    // הפעלה במקלדת או בנגישות אינה לחיצת עכבר: תמיד לחיצה בודדת.
    if (up == null) {
      widget.onTap();
      return;
    }
    final waits =
        !isSecond && (_waitingCount > 0 || (widget.waitIf?.call() ?? false));
    _previous = (
      kind: up.kind,
      position: up.position,
      opened: isSecond,
      waits: waits,
    );
    _window = Timer(kDoubleTapTimeout, () {
      _previous = null;
      if (!waits) return;
      _setWaiting(false);
      widget.onTap();
    });
    _minTime?.cancel();
    _minTime = Timer(kDoubleTapMinTime, () {});
    if (waits) return _setWaiting(true);
    if (!isSecond) {
      widget.onTap();
    } else if (!previous.opened) {
      widget.onDoubleTap!();
    }
  }

  @override
  void dispose() {
    _window?.cancel();
    _minTime?.cancel();
    _setWaiting(false);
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
