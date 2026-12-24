import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/scheduler.dart';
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

/// לחיצה שנקלטה: מקום וזמנים של הירידה והשחרור שלה.
class _Click {
  _Click(
    this.down,
    this.downAt,
    this.upAt, {
    required this.opened,
    required this.waits,
  });

  final PointerDownEvent down;
  final Duration downAt;
  final Duration upAt;
  final bool opened;
  final bool waits;

  /// כמה זמן הלחיצה העסיקה את ה-thread (עד סוף הפריים שגרמה). ב-Windows
  /// האירוע הבא מקבל את חותמת הזמן כשהוא מטופל, כלומר אחרי העבודה הזו.
  Duration busy = Duration.zero;

  /// כמו DoubleTapGestureRecognizer: הלחיצה השנייה יורדת עד [kDoubleTapTimeout]
  /// אחרי שחרור הראשונה, לא לפני [kDoubleTapMinTime] מירידתה, ובאותו מקום.
  bool isFollowedBy(PointerDownEvent next, Duration nextAt) =>
      _samePlace(next) &&
      nextAt - downAt >= kDoubleTapMinTime &&
      nextAt - upAt <= kDoubleTapTimeout + busy;

  /// כפתור "קופץ": ירידה שנייה פחות מ-[kDoubleTapMinTime] אחרי הראשונה היא
  /// אותה לחיצה.
  bool isBounce(PointerDownEvent next, Duration nextAt) =>
      _samePlace(next) && nextAt - downAt < kDoubleTapMinTime;

  bool _samePlace(PointerDownEvent next) =>
      next.kind == down.kind &&
      (next.position - down.position).distance <= kDoubleTapSlop;
}

class _FirstTapNowState extends State<FirstTapNow> {
  /// הלחיצה הנוכחית: ה-onTap של הכרטיס מגיע מהשחרור שלה, באותו אירוע.
  PointerDownEvent? _down;
  Duration _downAt = Duration.zero;
  PointerUpEvent? _up;
  _Click? _previous;

  /// זמן האירוע לפי חותמת הזמן שלו; לאירוע בלי חותמת (מדומה: בדיקות, נגישות)
  /// — הזמן שבו הגיע.
  late final Stopwatch _arrival =
      GestureBinding.instance.samplingClock.stopwatch()..start();
  Duration _timeOf(PointerEvent event) =>
      event.timeStamp == Duration.zero ? _arrival.elapsed : event.timeStamp;

  /// רק ללחיצה ממתינה: מפעיל אותה כלחיצה בודדת כשחלף החלון.
  Timer? _waitTimer;

  /// כל עוד לחיצה ממתינה, גם הלחיצות שאחריה (בכרטיסים אחרים) ממתינות, כדי
  /// שיפעלו בסדר שבו נלחצו.
  static int _waitingCount = 0;
  bool _waiting = false;

  void _setWaiting(bool waiting) {
    if (waiting == _waiting) return;
    _waiting = waiting;
    _waitingCount += waiting ? 1 : -1;
  }

  void _onPointerUp(PointerUpEvent event) {
    _up = event;
    scheduleMicrotask(() => _up = null);
  }

  void _onTap() {
    final down = _down;
    final up = _up;
    final previous = _previous;
    if (up != null &&
        down != null &&
        previous != null &&
        previous.isBounce(down, _downAt)) {
      return;
    }
    _up = null;
    _previous = null;
    _waitTimer?.cancel();
    _setWaiting(false);
    final isSecond =
        up != null &&
        down != null &&
        previous != null &&
        previous.isFollowedBy(down, _downAt);
    if (isSecond && previous.waits) {
      widget.onDoubleTap!();
      return;
    }
    // לחיצה ממתינה שלא נעשתה כפולה היא לחיצה בודדת.
    if (previous != null && previous.waits) widget.onTap();
    // הפעלה במקלדת או בנגישות אינה לחיצת עכבר: תמיד לחיצה בודדת.
    if (up == null || down == null) {
      widget.onTap();
      return;
    }
    final waits =
        !isSecond && (_waitingCount > 0 || (widget.waitIf?.call() ?? false));
    final click = _previous = _Click(
      down,
      _downAt,
      _timeOf(up),
      opened: isSecond,
      waits: waits,
    );
    if (waits) {
      _setWaiting(true);
      _waitTimer = Timer(kDoubleTapTimeout, () {
        _previous = null;
        _setWaiting(false);
        widget.onTap();
      });
      return;
    }
    if (isSecond && previous.opened) return;
    final busy = Stopwatch()..start();
    isSecond ? widget.onDoubleTap!() : widget.onTap();
    click.busy = busy.elapsed;
    SchedulerBinding.instance.addPostFrameCallback(
      (_) => click.busy = busy.elapsed,
    );
  }

  @override
  void dispose() {
    _waitTimer?.cancel();
    _setWaiting(false);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      onPointerDown: (event) {
        _down = event;
        _downAt = _timeOf(event);
      },
      onPointerUp: _onPointerUp,
      child: widget.builder(widget.onDoubleTap == null ? widget.onTap : _onTap),
    );
  }
}
