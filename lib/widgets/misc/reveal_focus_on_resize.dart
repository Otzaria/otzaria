import 'package:flutter/material.dart';
import 'package:otzaria/theme/app_density.dart';

/// שומר את הפריט שהמיקוד במקלדת עליו בתצוגה של הגלילה ש-[child] הוא, כשגובה
/// האזור או הצפיפות משתנים: הפריטים זזים, והגלילה נשארת במקומה.
///
/// תוכן שהשתנה מעצמו אינו מזיז את הגלילה, וגם לא מגע (מקלדת וירטואלית שנסגרת
/// משנה את הגובה), כדי לא לחטוף אותה ממי שגלל הלאה.
class RevealFocusOnResize extends StatefulWidget {
  const RevealFocusOnResize({super.key, required this.child});

  final Widget child;

  @override
  State<RevealFocusOnResize> createState() => _RevealFocusOnResizeState();
}

class _RevealFocusOnResizeState extends State<RevealFocusOnResize> {
  (double viewport, bool isCompact)? _last;

  bool _onMetrics(ScrollMetricsNotification notification) {
    if (notification.depth != 0) return false;
    final current = (
      notification.metrics.viewportDimension,
      AppDensity.of(context).isCompact,
    );
    final changed = _last != null && _last != current;
    _last = current;
    final focused = primaryFocus?.context;
    if (changed &&
        FocusManager.instance.highlightMode == FocusHighlightMode.traditional &&
        focused != null &&
        Scrollable.maybeOf(focused) ==
            Scrollable.maybeOf(notification.context)) {
      focused.findRenderObject()?.showOnScreen();
    }
    return false;
  }

  @override
  Widget build(BuildContext context) =>
      NotificationListener<ScrollMetricsNotification>(
        onNotification: _onMetrics,
        child: widget.child,
      );
}
