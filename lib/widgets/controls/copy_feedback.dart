import 'dart:async';

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/material.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/widgets/misc/rtl_icon.dart';

/// כמה זמן אייקון ה־V נשאר אחרי ההעתקה, לפני שהכפתור חוזר לסמל ההעתקה.
const Duration copyFeedbackHold = Duration(milliseconds: 1500);

/// מחליף אייקון באנימציה (הקטנה והעלמה של הישן, הגדלה והופעה של החדש).
/// במצב הפחתת אנימציות ההחלפה מיידית.
class AnimatedSwapIcon extends StatelessWidget {
  const AnimatedSwapIcon(
    this.icon, {
    super.key,
    this.size,
    this.directional = false,
  });

  final IconData icon;
  final double? size;

  /// true = האייקון עובר דרך [RtlIcon], כמו ב־`SecondaryIconButton`.
  final bool directional;

  @override
  Widget build(BuildContext context) {
    return AnimatedSwitcher(
      duration: AppMotion.duration(context, AppTokens.animFast),
      transitionBuilder: _transition,
      child: directional
          ? RtlIcon(icon, key: ValueKey(icon), size: size)
          : Icon(icon, key: ValueKey(icon), size: size),
    );
  }

  static Widget _transition(Widget child, Animation<double> animation) =>
      FadeTransition(
        opacity: animation,
        child: ScaleTransition(scale: animation, child: child),
      );
}

/// מנהל את משוב ההעתקה של כפתור אייקון: אחרי לחיצה האייקון מתחלף ל־V, ואחרי
/// [copyFeedbackHold] חוזר לסמל ההעתקה.
///
/// ה־[builder] מקבל את האייקון הנוכחי ואת הפעולה ללחיצה, ומציג את הכפתור
/// במראה של האתר. [onCopy] null = הכפתור מושבת.
class CopyFeedbackBuilder extends StatefulWidget {
  const CopyFeedbackBuilder({
    super.key,
    required this.onCopy,
    required this.copyIdentity,
    required this.builder,
  });

  /// מחזיר true כשהטקסט נכתב ללוח.
  final Future<bool> Function()? onCopy;

  /// זהות התוכן, כדי שמשוב מכרטיס ממוחזר לא ישויך לתוצאה אחרת.
  final Object copyIdentity;
  final Widget Function(
    BuildContext context,
    IconData icon,
    VoidCallback? onPressed,
  )
  builder;

  @override
  State<CopyFeedbackBuilder> createState() => _CopyFeedbackBuilderState();
}

class _CopyFeedbackBuilderState extends State<CopyFeedbackBuilder> {
  Timer? _revertTimer;
  bool _copied = false;
  int _request = 0;

  @override
  void didUpdateWidget(CopyFeedbackBuilder oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.copyIdentity != widget.copyIdentity ||
        widget.onCopy == null) {
      _request++;
      _revertTimer?.cancel();
      _copied = false;
    }
  }

  @override
  void dispose() {
    _revertTimer?.cancel();
    super.dispose();
  }

  Future<void> _handlePressed() async {
    final copy = widget.onCopy;
    if (copy == null) return;
    final request = ++_request;
    final copied = await copy();
    if (!mounted || request != _request || !copied) return;
    _revertTimer?.cancel();
    setState(() => _copied = true);
    _revertTimer = Timer(copyFeedbackHold, () {
      if (mounted) setState(() => _copied = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    return widget.builder(
      context,
      _copied ? FluentIcons.checkmark_24_regular : FluentIcons.copy_24_regular,
      widget.onCopy == null ? null : _handlePressed,
    );
  }
}
