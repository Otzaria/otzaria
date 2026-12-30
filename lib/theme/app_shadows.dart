import 'package:flutter/material.dart';
import 'package:otzaria/theme/app_tokens.dart';

/// צללים של משטחים מוגבהים (DD-12).
///
/// כרטיס ומשטח רגיל לא מקבלים צל אלא מסגרת `outlineVariant`. צל יש רק
/// לשתי רמות ההגבהה: [AppTokens.elevation1] (סרגל עליון וחלונית מוצמדת)
/// ו־[AppTokens.elevation2] (תפריט, tooltip, חלונית צפה וגרירה).
class AppShadows {
  AppShadows._();

  /// צבע הצל של כל משטח מוגבה, ל־`shadowColor` של [Material].
  static Color color(ColorScheme cs) => cs.shadow.withValues(alpha: 0.22);

  /// הצל של משטח צף שמצויר ב־[BoxDecoration] ולא ב־[Material].
  static List<BoxShadow> floating(ColorScheme cs) => [
    BoxShadow(color: color(cs), blurRadius: 8, offset: const Offset(0, 2)),
  ];

  /// גובה הצל שאזור קבוע מטיל על רשימה שנגללת מתחתיו.
  static const double scrollEdgeExtent = AppTokens.spaceMD + AppTokens.spaceXS;

  /// מצייר ב־[rect] את הצל הזה בעוצמה [strength] (0 עד 1). התוכן נמוג תחתיו אל
  /// הרקע [surface], והצל נחלש לקראת הצדדים כדי שלא ייחתך בהם.
  static void paintScrollEdge(
    Canvas canvas,
    Rect rect, {
    required ColorScheme scheme,
    required Color surface,
    double strength = 1,
  }) {
    if (strength <= 0) return;
    void fill(LinearGradient gradient, [BlendMode mode = BlendMode.srcOver]) =>
        canvas.drawRect(
          rect,
          Paint()
            ..blendMode = mode
            ..shader = gradient.createShader(rect),
        );

    canvas.saveLayer(
      rect,
      Paint()..color = scheme.shadow.withValues(alpha: strength),
    );
    fill(_scrollEdgeFade(surface));
    canvas.saveLayer(rect, Paint());
    fill(_scrollEdge(scheme));
    fill(_scrollEdgeSidesMask(scheme), BlendMode.dstIn);
    canvas
      ..restore()
      ..restore();
  }

  /// מתחיל מאפס: צל שמתחיל בשיאו מצייר קו חד בקצה הרשימה.
  static LinearGradient _scrollEdge(ColorScheme cs) {
    // שחור על רקע כהה כמעט לא נראה, ולכן בכהה הצל חזק יותר.
    final peak = cs.brightness == Brightness.dark ? 0.3 : 0.07;
    Color at(double share) => cs.shadow.withValues(alpha: peak * share);
    return LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: [at(0), at(0.71), at(1), at(0.88), at(0.48), at(0)],
      stops: const [0, 0.1, 0.3, 0.5, 0.75, 1],
    );
  }

  static LinearGradient _scrollEdgeFade(Color surface) => LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: [
      for (final alpha in const [1.0, 0.84, 0.5, 0.16, 0.0])
        surface.withValues(alpha: alpha),
    ],
    stops: const [0, 0.18, 0.35, 0.52, 0.7],
  );

  static LinearGradient _scrollEdgeSidesMask(ColorScheme cs) {
    final clear = cs.shadow.withValues(alpha: 0);
    return LinearGradient(
      colors: [clear, cs.shadow, cs.shadow, clear],
      stops: const [0, 0.12, 0.88, 1],
    );
  }
}
