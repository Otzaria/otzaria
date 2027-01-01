import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';
import 'package:otzaria/theme/theme_exports.dart';

/// רוחב היעד לקובייה — ברוחב הפאנל שבברירת מחדל נכנסות ארבע קוביות בשורה.
const double kToolTileTargetWidth = 88;

/// רוחב היעד לקובייה בחלונית רחבה.
const double kToolTileWideTargetWidth = 120;

/// רוחבי הרשת שביניהם גדלים בהדרגה הקובייה, האייקון והתווית.
const double _narrowGridWidth = 400;
const double _wideGridWidth = 800;

/// מידות קוביית כלי, משותפות לכל רשת שנראית כמו לוח הכלים.
abstract final class ToolTileMetrics {
  static const double maxIconSize = 36;
  static const double minIconSize = 16;

  /// מקובייה זו והלאה התווית עולה דרגה בסולם הטקסט.
  static const double _largeLabelTileExtent = 104;

  static double _spread(double gridWidth) =>
      ((gridWidth - _narrowGridWidth) / (_wideGridWidth - _narrowGridWidth))
          .clamp(0.0, 1.0);

  /// עלייה תלולה יותר של רוחב היעד הייתה מורידה עמודה דווקא כשהפאנל מתרחב.
  static int columnsFor(double gridWidth) {
    final target = lerpDouble(
      kToolTileTargetWidth,
      kToolTileWideTargetWidth,
      _spread(gridWidth),
    )!;
    return math.max(2, (gridWidth / target).floor());
  }

  /// מספר העמודות ל-[count] קוביות בלוח שגובהו לפי תוכנו: עמודה אחת פחות
  /// כשכך השורה האחרונה מלאה יותר, כדי שלא תישאר בה קובייה בודדת.
  static int balancedColumnsFor(double gridWidth, int count) {
    final columns = columnsFor(gridWidth);
    if (columns <= 2) return columns;
    int emptyCells(int columns) => (columns - count % columns) % columns;
    return emptyCells(columns - 1) < emptyCells(columns)
        ? columns - 1
        : columns;
  }

  /// גובה שורה בלוח שגובהו לפי תוכנו: מהגובה הזה התווית בדרגה הגדולה.
  static double balancedRowExtentFor(double gridWidth) =>
      math.max(_largeLabelTileExtent, steadyTileExtentFor(gridWidth));

  /// הקובייה הקטנה ביותר ברוחב [gridWidth] או בכל רוחב גדול ממנו. עמודה נוספת
  /// מקטינה את הקובייה, ומידה שנגזרת מכאן אינה קטנה יחד איתה.
  static double steadyTileExtentFor(double gridWidth) {
    const gap = AppTokens.spaceSM;
    const slope =
        (kToolTileWideTargetWidth - kToolTileTargetWidth) /
        (_wideGridWidth - _narrowGridWidth);
    final columns = columnsFor(gridWidth);
    var extent = math.min(
      (gridWidth - gap * (columns - 1)) / columns,
      kToolTileWideTargetWidth - gap,
    );
    if (gridWidth >= _wideGridWidth) return extent;
    for (var next = columns + 1; ; next++) {
      // רוחב היעד בנקודה שבה נוספת העמודה, שם הקובייה הקטנה ביותר.
      final target =
          ((kToolTileTargetWidth - slope * _narrowGridWidth) /
                  (1 - slope * next))
              .clamp(kToolTileTargetWidth, kToolTileWideTargetWidth);
      if (target == kToolTileWideTargetWidth) return extent;
      extent = math.min(extent, target - gap + gap / next);
    }
  }

  /// הגודל המרבי של האייקון גדל עם רוחב הרשת, עד [AppTokens.iconXL].
  static double maxIconSizeFor(double gridWidth) =>
      lerpDouble(maxIconSize, AppTokens.iconXL, _spread(gridWidth))!;

  static TextStyle labelStyleFor(TextTheme textTheme, double tileExtent) =>
      tileExtent < _largeLabelTileExtent
      ? textTheme.labelSmall!
      : textTheme.labelMedium!;

  /// התווית קטנה ובשתי שורות, כדי שרוב הקובייה תישאר לאייקון.
  static const double labelFontSize = 11;
  static const double labelLineHeight = 1.2;
  static const double labelBlockHeight = labelFontSize * labelLineHeight * 2;

  /// גובה שתי שורות התווית בהגדלת הטקסט של המשתמש.
  static double labelBlockHeightFor(
    TextScaler scaler, {
    double fontSize = labelFontSize,
  }) => scaler.scale(fontSize) * labelLineHeight * 2;

  /// גודל האייקון לגובה הפנוי בקובייה: כל מה שנשאר אחרי שתי שורות התווית.
  /// כך פאנל מצומצם מקטין את האייקון במקום לחתוך את הכתב.
  static double iconSizeFor(
    double availableHeight, {
    double max = maxIconSize,
    double labelHeight = labelBlockHeight,
  }) {
    if (!availableHeight.isFinite) return max;
    return (availableHeight - AppTokens.spaceXS - labelHeight).clamp(
      minIconSize,
      max,
    );
  }

  /// גודל האייקון בקובייה של [tileExtent], לפי סגנון התווית והגדלת הטקסט.
  static double tileIconSizeFor(
    double tileExtent, {
    required double max,
    required TextTheme textTheme,
    required TextScaler textScaler,
  }) {
    double sizeAt(double extent) => iconSizeFor(
      extent - AppTokens.spaceXS * 2,
      max: max,
      labelHeight: labelBlockHeightFor(
        textScaler,
        fontSize: labelStyleFor(textTheme, extent).fontSize!,
      ),
    ).floorToDouble();
    final size = sizeAt(tileExtent);
    // התווית הגדולה תופסת גובה: בלי התקרה האייקון היה קטן במעבר אליה.
    return tileExtent < _largeLabelTileExtent
        ? math.min(size, sizeAt(_largeLabelTileExtent))
        : size;
  }
}
