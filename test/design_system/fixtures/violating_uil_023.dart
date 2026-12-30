import 'package:flutter/material.dart';

Widget a(Widget child) => AnimatedOpacity(
  opacity: 1,
  duration: const Duration(milliseconds: 200), // LINT
  child: child,
);
Widget b(Widget child) => AnimatedSwitcher(
  duration: Duration(milliseconds: 150), // LINT
  child: child,
);
Widget c() => TweenAnimationBuilder<double>(
  tween: Tween(begin: 0, end: 1),
  duration: const Duration(seconds: 1), // LINT
  builder: (context, v, _) => Opacity(opacity: v),
);
AnimationController d(TickerProvider vsync) => AnimationController(
  vsync: vsync,
  duration: const Duration(milliseconds: 300), // LINT
);
Future<void> e(ScrollController c) => c.animateTo(
  0,
  duration: const Duration(milliseconds: 250), // LINT
  curve: Curves.easeOut,
);
Future<void> f(PageController c) => c.nextPage(
  duration: const Duration(milliseconds: 300), // LINT
  curve: Curves.ease,
);
Future<void> g(PageController c) => c.previousPage(
  duration: const Duration(milliseconds: 300), // LINT
  curve: Curves.ease,
);
const Duration _kTurn = Duration(milliseconds: 500);
Widget h(Widget child) => AnimatedOpacity(
  opacity: 1,
  duration: _kTurn, // LINT
  child: child,
);

class TurnState extends State<StatefulWidget>
    with SingleTickerProviderStateMixin {
  static const Duration _kPageTurnDuration = Duration(milliseconds: 500);
  late final AnimationController controller = AnimationController(
    vsync: this,
    duration: _kPageTurnDuration, // LINT
  );

  @override
  Widget build(BuildContext context) => const SizedBox();
}

// motion30b: טוקן משך (AppTokens.anim*, Durations.*) שלא עובר דרך AppMotion
// נשאר אותו משך גם כשהמערכת מבקשת להפחית אנימציות.
class AppTokens {
  static const Duration animFast = Duration(milliseconds: 150);
  static const Duration animNormal = Duration(milliseconds: 250);
}

Widget tokenFade(Widget child) => AnimatedOpacity(
  opacity: 1,
  duration: AppTokens.animFast, // LINT
  child: child,
);
Widget materialDuration(Widget child) => AnimatedRotation(
  turns: 0.5,
  duration: Durations.short3, // LINT
  child: child,
);
AnimationController tokenController(TickerProvider vsync) =>
    AnimationController(
      vsync: vsync,
      duration: AppTokens.animNormal, // LINT
    );
Future<void> tokenScroll(ScrollPosition p) => p.animateTo(
  0,
  duration: AppTokens.animFast, // LINT
  curve: Curves.easeOut,
);
Widget tokenWhenIdle(bool dragging, Widget child) => AnimatedContainer(
  duration: dragging ? Duration.zero : AppTokens.animFast, // LINT
  child: child,
);
Future<void> keyboardMove(ScrollPosition p) => p.moveTo(
  10,
  duration: const Duration(milliseconds: 100), // LINT
);

class OffsetController {
  Future<void> animateScroll({required double offset, Duration? duration}) =>
      Future.value();
}

Future<void> offsetScroll(OffsetController c) => c.animateScroll(
  offset: 40,
  duration: const Duration(milliseconds: 100), // LINT
);
