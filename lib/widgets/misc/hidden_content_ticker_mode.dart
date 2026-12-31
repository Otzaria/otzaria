import 'dart:async';

import 'package:flutter/material.dart';
import 'package:otzaria/theme/app_tokens.dart';

/// [TickerMode] לתוכן שמוסתר ונשאר חי (כרטיסיית רקע, חלונית סגורה).
///
/// תיאור צף פתוח בולע כל Escape בתוכנה עד שאנימציית הסגירה שלו מסתיימת. כיבוי
/// האנימציות באמצע היה משאיר אותו פתוח בלי סוף, ולכן הוא נסגר קודם.
class HiddenContentTickerMode extends StatefulWidget {
  const HiddenContentTickerMode({
    super.key,
    required this.enabled,
    required this.child,
  });

  final bool enabled;
  final Widget child;

  @override
  State<HiddenContentTickerMode> createState() =>
      _HiddenContentTickerModeState();
}

class _HiddenContentTickerModeState extends State<HiddenContentTickerMode> {
  Timer? _muteTimer;

  @override
  void didUpdateWidget(HiddenContentTickerMode oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.enabled == oldWidget.enabled) return;
    _muteTimer?.cancel();
    _muteTimer = !widget.enabled && Tooltip.dismissAllToolTips()
        ? Timer(AppTokens.animNormal, () => setState(() => _muteTimer = null))
        : null;
  }

  @override
  void dispose() {
    _muteTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => TickerMode(
    enabled: widget.enabled || _muteTimer != null,
    child: widget.child,
  );
}
