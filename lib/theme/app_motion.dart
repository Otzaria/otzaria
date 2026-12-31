import 'package:flutter/material.dart';
import 'package:otzaria/theme/app_tokens.dart';
import 'package:otzaria/theme/system_motion.dart';

/// משכי התנועה של הממשק, בכפוף להעדפת "הפחתת אנימציות" של המערכת.
///
/// לאנימציות ממשק בלבד (חלונית, לשונית, הרחבה). אנימציה שמעבירה מידע,
/// כמו התקדמות, לא עוברת כאן.
class AppMotion {
  AppMotion._();

  /// [token] (בדרך כלל `AppTokens.anim*`), או [Duration.zero] כשהמערכת
  /// מבקשת להפחית אנימציות.
  static Duration duration(BuildContext context, Duration token) =>
      reduced(context) ? Duration.zero : token;

  /// האם המערכת מבקשת להפחית אנימציות.
  static bool reduced(BuildContext context) =>
      MediaQuery.maybeDisableAnimationsOf(context) ?? false;

  /// הפחתת אנימציות לפי המערכת, לקוד שרץ ב-initState לפני שאפשר לקרוא
  /// MediaQuery (המקור של `MediaQueryData.disableAnimations`, יחד עם
  /// [SystemMotionScope]).
  static bool get reducedByPlatform =>
      WidgetsBinding
          .instance
          .platformDispatcher
          .accessibilityFeatures
          .disableAnimations ||
      SystemMotion.animationsOff.value;

  /// משך של `AnimationController` שנבנה ב-initState: [duration], או אפס
  /// בהפחתת אנימציות, ואז `forward`/`reverse` מגיעים מיד למצב הסיום.
  static Duration controller(Duration duration) =>
      reducedByPlatform ? Duration.zero : duration;

  /// הפיכת דף ב־PDF: משך אחד לכל המסכים (הכרעת בעל הפרויקט 18.11). עובר דרך
  /// [controller] או [duration], ולכן מתאפס בהפחתת אנימציות.
  static const Duration pageTurn = Duration(milliseconds: 500);

  /// הפיכת כפולה ב"צורת הדף". ארוכה מ-[pageTurn] ואינה מעכבת: לחיצה באמצע
  /// מסיימת אותה, ומקש מוחזק הופך במשך [pageTurn].
  static const Duration bookPageTurn = Duration(milliseconds: 800);

  /// משך החלפת לשונית ל-`TabController.animationDuration`.
  static Duration get tabSwitch => controller(AppTokens.animPanelSlide);

  /// גלילה מונפשת (DD-21): [animate] במשך [token], או [jump] כשהמערכת מבקשת
  /// להפחית אנימציות. `animateTo`/`scrollTo` לא מקבלים משך 0, ולכן הקפיצה
  /// מפורשת. ל־`Scrollable.ensureVisible` מספיק [duration]: הוא קופץ במשך 0.
  static Future<void> scroll(
    BuildContext context,
    Duration token, {
    required Future<void> Function(Duration duration) animate,
    required void Function() jump,
  }) {
    if (reduced(context)) {
      jump();
      return Future<void>.value();
    }
    return animate(token);
  }

  /// [scroll] של [position] אל [offset].
  static Future<void> scrollPosition(
    ScrollPosition position,
    double offset,
    Duration token, {
    Curve curve = AppTokens.curveStandard,
  }) => scroll(
    position.context.storageContext,
    token,
    animate: (duration) =>
        position.animateTo(offset, duration: duration, curve: curve),
    jump: () => position.jumpTo(offset),
  );
}

/// בקר לשוניות שקורא את העדפת התנועה בכל מעבר, גם בחלון שכבר פתוח.
class AppTabController extends TabController {
  AppTabController({
    required super.length,
    required super.vsync,
    super.initialIndex,
  });

  @override
  Duration get animationDuration => AppMotion.tabSwitch;

  @override
  void animateTo(int value, {Duration? duration, Curve curve = Curves.ease}) {
    super.animateTo(
      value,
      duration: duration ?? animationDuration,
      curve: curve,
    );
  }
}
