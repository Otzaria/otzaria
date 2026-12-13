import 'package:flutter/widgets.dart';
import 'package:otzaria/theme/theme_exports.dart';

/// רוחב היעד לקובייה — ברוחב הפאנל שבברירת מחדל נכנסות ארבע קוביות בשורה.
const double kToolTileTargetWidth = 88;

/// מידות קוביית כלי, משותפות לכל רשת שנראית כמו לוח הכלים.
abstract final class ToolTileMetrics {
  static const double maxIconSize = 36;
  static const double minIconSize = 20;

  /// התווית קטנה ובשתי שורות, כדי שרוב הקובייה תישאר לאייקון.
  static const double labelFontSize = 11;
  static const double labelLineHeight = 1.2;
  static const double labelBlockHeight = labelFontSize * labelLineHeight * 2;

  /// גובה שתי שורות התווית בהגדלת הטקסט של המשתמש.
  static double labelBlockHeightFor(TextScaler scaler) =>
      scaler.scale(labelFontSize) * labelLineHeight * 2;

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
}
