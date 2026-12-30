import 'package:flutter/material.dart';
import 'package:otzaria/theme/theme_exports.dart';

/// שומר את הכותרת שנלחצה במקומה כשקטע שמעליה נסגר. פתיחה אינה גוללת את
/// המסך, חוץ מכותרת שבתחתיתו: היא עולה רק עד שרואים שנפתח מתחתיה משהו.
class AccordionScroll {
  AccordionScroll(TickerProvider vsync)
    : _controller = AnimationController(vsync: vsync);

  /// רץ במקביל לאנימציה של [ExpandableCard]: אותו משך ואותה עקומה, ולכן
  /// הגלילה מקזזת בכל פריים בדיוק את מה שנסגר.
  final AnimationController _controller;
  VoidCallback? _listener;

  /// נקרא לפני שהמצב מתעדכן. [header] הוא הכותרת שנלחצה. [closingHeight] הוא
  /// גובה התוכן שנסגר מעליה, או 0. [opening] false כשהיא עצמה נסגרת.
  void run({
    required BuildContext header,
    required double closingHeight,
    required bool opening,
  }) {
    _stop();
    final position = Scrollable.of(header).position;
    final total =
        (opening ? _missingBelow(position, header, closingHeight) : 0) -
        closingHeight;
    if (total == 0) return;

    var done = 0.0;
    void follow() {
      final next = total * AppTokens.curveStandard.transform(_controller.value);
      final target = position.pixels + next - done;
      done = next;
      if (target != position.pixels) {
        position.jumpTo(target < 0 ? 0 : target);
      }
    }

    final duration = AppMotion.duration(header, AppTokens.animNormal);
    if (duration == Duration.zero) {
      _controller.value = 1;
      follow();
      return;
    }
    _listener = follow;
    _controller
      ..addListener(follow)
      ..duration = duration
      ..forward(from: 0);
  }

  /// כמה חסר מתחת ל-[header] כדי שתיראה גם שורה אחת, בגובה שלה.
  double _missingBelow(
    ScrollPosition position,
    BuildContext header,
    double closingHeight,
  ) {
    final viewport =
        position.context.notificationContext?.findRenderObject() as RenderBox?;
    final box = header.findRenderObject() as RenderBox?;
    if (viewport == null || box == null) return 0;
    final top = box.localToGlobal(Offset.zero, ancestor: viewport).dy;
    // בראש הרשימה אין מה לגלול, והכותרת עולה יחד עם מה שנסגר.
    final rises = closingHeight - position.pixels;
    final missing =
        top -
        (rises > 0 ? rises : 0) +
        2 * box.size.height -
        viewport.size.height;
    return missing > 0 ? missing : 0;
  }

  void _stop() {
    if (_listener case final listener?) _controller.removeListener(listener);
    _listener = null;
  }

  void dispose() {
    _stop();
    _controller.dispose();
  }
}
