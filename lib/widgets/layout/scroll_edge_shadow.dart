import 'package:flutter/material.dart';
import 'package:otzaria/theme/app_motion.dart';
import 'package:otzaria/theme/app_shadows.dart';
import 'package:otzaria/theme/app_surfaces.dart';
import 'package:otzaria/theme/app_tokens.dart';

/// צל בראש רשימה אנכית ([child]) בחלונית צד שיש מעליה אזור קבוע, כמו שדה
/// חיפוש. מופיע רק כשתוכן גלול אל מתחת לקצה.
class ScrollEdgeShadow extends StatefulWidget {
  const ScrollEdgeShadow({super.key, required this.child});

  final Widget child;

  @override
  State<ScrollEdgeShadow> createState() => _ScrollEdgeShadowState();
}

class _ScrollEdgeShadowState extends State<ScrollEdgeShadow> {
  final _strength = ValueNotifier<double>(0);

  @override
  void didUpdateWidget(ScrollEdgeShadow oldWidget) {
    super.didUpdateWidget(oldWidget);
    // תוכן אחר שאינו נגלל לא ידווח על מידות, והצל היה נשאר.
    if (!Widget.canUpdate(oldWidget.child, widget.child)) _strength.value = 0;
  }

  @override
  void dispose() {
    _strength.dispose();
    super.dispose();
  }

  bool _onNotification(Notification notification) {
    // שינוי מידות מדווח גם בפתיחה במקום שמור ובתיקון מיקום, בלי אירוע גלילה.
    final metrics = switch (notification) {
      ScrollMetricsNotification(depth: 0, :final metrics) => metrics,
      ScrollUpdateNotification(depth: 0, :final metrics) => metrics,
      _ => null,
    };
    if (metrics != null && metrics.axisDirection == AxisDirection.down) {
      _strength.value = (metrics.extentBefore / AppShadows.scrollEdgeExtent)
          .clamp(0.0, 1.0);
    }
    return false;
  }

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.passthrough,
    children: [
      NotificationListener<Notification>(
        onNotification: _onNotification,
        child: widget.child,
      ),
      PositionedDirectional(
        top: 0,
        start: 0,
        end: 0,
        height: AppShadows.scrollEdgeExtent,
        child: IgnorePointer(
          child: ValueListenableBuilder(
            valueListenable: _strength,
            builder: (context, strength, child) => AnimatedOpacity(
              opacity: strength,
              duration: AppMotion.duration(context, AppTokens.animFast),
              curve: AppTokens.curveEnter,
              child: child,
            ),
            child: CustomPaint(
              painter: _EdgePainter(
                scheme: Theme.of(context).colorScheme,
                surface: AppSurfaces.cardDialogBackground(context),
              ),
            ),
          ),
        ),
      ),
    ],
  );
}

class _EdgePainter extends CustomPainter {
  const _EdgePainter({required this.scheme, required this.surface});

  final ColorScheme scheme;
  final Color surface;

  @override
  void paint(Canvas canvas, Size size) => AppShadows.paintScrollEdge(
    canvas,
    Offset.zero & size,
    scheme: scheme,
    surface: surface,
  );

  @override
  bool shouldRepaint(_EdgePainter old) =>
      scheme != old.scheme || surface != old.surface;
}
