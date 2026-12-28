// lib/widgets/navigation/nav_rail_item.dart
//
// NavRailItem — כפתור ניווט אנכי בסגנון Material 3.
//
// **שימוש:**
// ```dart
// NavRailItem(
//   icon: FluentIcons.library_24_regular,
//   iconFilled: FluentIcons.library_24_filled,
//   label: 'ספרייה',
//   isSelected: _currentIndex == 0,
//   onTap: () => _navigate(0),
//   tooltip: 'Ctrl+L',
// )
// ```

import 'dart:math';

import 'package:flutter/material.dart';
import 'package:otzaria_icons/otzaria_icons.dart';
import 'package:otzaria/theme/app_tokens.dart';
import 'package:otzaria/theme/layout_tokens.dart';
import 'package:otzaria/widgets/controls/contained_tooltip.dart';
import 'package:otzaria/widgets/misc/rtl_icon.dart';
import 'package:otzaria/widgets/text/overflow_tooltip_text.dart';
import 'package:otzaria/theme/app_motion.dart';

class NavRailItem extends StatelessWidget {
  /// רוחב הפריט במצב רגיל ובמצב קומפקטי. ה-SizedBox העוטף את הסרגל חייב
  /// להשתמש באותו ערך, אחרת ייווצר overflow בין רוחב הסרגל לרוחב הפריטים.
  static const double width = LayoutConstraints.navRailWidth;
  static const double compactWidth = LayoutConstraints.navRailWidthCompact;

  /// רוחב הסרגל והפריט כש-[iconOnly]: בדיוק יעד הלחיצה, 40 במחשב ו-48 במגע.
  static double iconOnlyWidth(BuildContext context) =>
      Theme.of(context).materialTapTargetSize == MaterialTapTargetSize.padded
      ? kMinInteractiveDimension
      : LayoutConstraints.navRailWidthIconOnly;

  /// רוחב מינימלי לאינדיקטור הבחירה (ה-pill) — מצטמצם במצב קומפקטי כדי
  /// לשמור על יחס שוליים דומה לרוחב הסרגל.
  static const double _indicatorWidth = 56;
  static const double _compactIndicatorWidth = 40;

  /// גובה הכפתור במצב קומפקטי עם תווית (הגלולה של M3, 32). הרגיל נקבע מהריפוד
  /// של [IconButton], ואז שבעה פריטים כבר לא נכנסים בחלון של 440.
  static const double _compactIndicatorHeight = 32;

  /// הרווח בין הכפתור לתווית שמתחתיו. בקומפקטי התווית צמודה לכפתור שלה,
  /// והרווח כולו בין פריט לפריט.
  static const double _labelGap = 2;
  static const double _compactLabelGap = 0;

  /// אייקון רגיל (כשלא נבחר). חובה כשלא הועבר [imageAsset].
  final IconData? icon;

  /// אייקון filled (כשנבחר) — אופציונלי
  final IconData? iconFilled;

  /// נכס תמונה לשימוש במקום [icon]. מועדף אם קיים — תואם לכלים שמשתמשים
  /// בלוגו ייחודי (כמו "שמור וזכור") במקום באייקון Fluent.
  ///
  /// כשמשתמשים ב-imageAsset, ההנפשה regular↔filled לא רלוונטית (אותה
  /// תמונה לשני המצבים, רק הצבע משתנה).
  final String? imageAsset;

  /// תווית מתחת לאייקון
  final String label;

  /// האם פריט זה נבחר
  final bool isSelected;

  /// Callback בעת לחיצה
  final VoidCallback onTap;

  /// טקסט Tooltip (לרוב קיצור מקלדת) — אופציונלי. טקסט שחוזר על [label]
  /// לא מוצג. [label] שנחתך ברוחב הסרגל מוצג במלואו בריחוף עליו, ובלי
  /// קיצור גם בריחוף על הכפתור.
  final String? tooltip;

  /// האם להדגיש את הפריט בגלל סיור מודרך
  final bool isTourHighlighted;

  /// מפתח לאזור המדויק שמסומן בסיור המודרך.
  final Key? tourTargetKey;

  /// מפתח לפריט הניווט כולו, כולל התווית.
  final Key? tourItemKey;

  /// מצמצם את רוחב הפריט ([compactWidth] במקום [width]).
  final bool compact;

  /// אייקון בלבד, ברוחב [iconOnlyWidth]: השם עובר ל-tooltip, עם [tooltip]
  /// בסוגריים, ונשאר השם הנגיש של הכפתור. גובר על [compact].
  final bool iconOnly;

  const NavRailItem({
    super.key,
    this.icon,
    this.iconFilled,
    this.imageAsset,
    required this.label,
    required this.isSelected,
    required this.onTap,
    this.tooltip,
    this.tourTargetKey,
    this.tourItemKey,
    this.isTourHighlighted = false,
    this.compact = false,
    this.iconOnly = false,
  }) : assert(
         icon != null || imageAsset != null,
         'NavRailItem requires either icon or imageAsset',
       );

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    final iconColor = isSelected
        ? cs.onSecondaryContainer
        : iconOnly && isTourHighlighted
        // בלי תווית מודגשת, האייקון הוא שמסמן את היעד של הסיור.
        ? cs.primary
        : cs.onSurfaceVariant;

    // ── אייקון עם אנימציה regular ↔ filled ──────────────────────────────
    // עבור image-asset אין נפרד "filled" — מתחלף רק הצבע. עבור IconData
    // משתמשים ב-AnimatedSwitcher כדי לאניים regular↔filled.
    Widget iconWidget = imageAsset != null
        ? ImageIcon(AssetImage(imageAsset!), size: 24, color: iconColor)
        : AnimatedSwitcher(
            duration: AppMotion.duration(context, AppTokens.animNormal),
            switchInCurve: Curves.easeInOutCubicEmphasized,
            switchOutCurve: Curves.easeInOutCubicEmphasized,
            transitionBuilder: (child, animation) => FadeTransition(
              opacity: animation,
              child: ScaleTransition(scale: animation, child: child),
            ),
            child: _buildIcon(
              isSelected && iconFilled != null ? iconFilled! : icon!,
              iconColor,
            ),
          );

    final compactLabelled = compact && !iconOnly;
    final wholeItemTaps = compact || iconOnly;
    final railWidth = iconOnly
        ? iconOnlyWidth(context)
        : compact
        ? compactWidth
        : width;

    final labelStyle = Theme.of(context).textTheme.labelSmall!.copyWith(
      color: isSelected
          ? cs.onSecondaryContainer
          : isTourHighlighted
          ? cs.primary
          : cs.onSurfaceVariant,
      fontWeight: isTourHighlighted ? FontWeight.bold : FontWeight.normal,
    );
    final labelTruncated = textOverflows(
      context: context,
      text: label,
      style: labelStyle,
      maxLines: 1,
      maxWidth: railWidth,
    );
    // טולטיפ שחוזר על התווית שמתחת לאייקון מיותר, אלא אם היא נחתכה.
    final repeatsLabel = tooltipRepeatsLabel(tooltip, label);
    if (iconOnly) {
      final shortcut = tooltip ?? '';
      final rtl = Directionality.of(context) == TextDirection.rtl;
      iconWidget = Tooltip(
        message: shortcut.isEmpty ? label : '$label ($shortcut)',
        // השם והקיצור נמסרים לקורא המסך מה-Semantics של הפריט, פעם אחת.
        excludeFromSemantics: true,
        // לצד הסרגל ולא מעל הכפתור: בלי תוויות אין רווח בין האייקונים, ובלון
        // מעל הכפתור היה מסתיר את האייקון שמעליו (#7333).
        positionDelegate: (position) =>
            _besideRailPosition(position, railWidth: railWidth, rtl: rtl),
        // כל הכפתור מציג את השם, לא רק האייקון.
        child: SizedBox.square(
          dimension: LayoutConstraints.navRailWidthIconOnly,
          child: Center(child: iconWidget),
        ),
      );
    } else if (!repeatsLabel || labelTruncated) {
      iconWidget = Tooltip(
        message: repeatsLabel ? label : tooltip!,
        // קורא המסך כבר מקבל את השם המלא מהתווית.
        excludeFromSemantics: repeatsLabel,
        // מעל הכפתור, כמקובל (ובראש החלון — מתחתיו): לא עליו, שם הסמן מסתיר
        // את הקיצור (#7727). בשורה אחת, צמוד לכפתור (חצי האייקון + הריפוד), הוא
        // מכסה רק את התווית של הפריט שמעל ולא את האייקון שלו (#7333). מעל
        // תוסף במצב HWND חלון התוסף נחתך סביב הבלון
        // (Otzaria/flutter_inappwebview#81).
        preferBelow: false,
        verticalOffset:
            AppTokens.spaceSMD +
            (compact ? AppTokens.spaceXS : AppTokens.spaceSM),
        child: iconWidget,
      );
    }
    Widget labelText = Text(
      label,
      textAlign: TextAlign.center,
      overflow: TextOverflow.ellipsis,
    );
    if (labelTruncated) {
      labelText = Tooltip(
        message: label,
        excludeFromSemantics: true,
        child: labelText,
      );
    }

    final item = SizedBox(
      key: tourItemKey,
      width: railWidth,
      child: Padding(
        padding: EdgeInsets.symmetric(
          vertical: iconOnly ? AppTokens.space2XS : AppTokens.spaceXS,
        ),
        // התווית שמתחת לכפתור היא שמו הנגיש; ה-tooltip הוא קיצור המקשים.
        // בלי תווית שניהם נמסרים מכאן, ולכן ההכרזה זהה.
        child: MergeSemantics(
          child: Semantics(
            selected: isSelected,
            label: iconOnly ? label : null,
            tooltip: iconOnly ? tooltip : null,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                // ── Active Indicator ────────────────────────────────────────
                AnimatedScale(
                  // ההקטנה מקטינה גם את שטח הלחיצה, ובאייקונים בלבד הכפתור הוא
                  // בדיוק יעד הלחיצה (40, ובמגע 48).
                  scale: isSelected || iconOnly ? 1.0 : 0.95,
                  duration: AppMotion.duration(context, AppTokens.animNormal),
                  curve: Curves.easeInOutCubicEmphasized,
                  child: AnimatedContainer(
                    duration: AppMotion.duration(context, AppTokens.animNormal),
                    curve: Curves.easeInOutCubicEmphasized,
                    decoration: BoxDecoration(
                      color: isSelected
                          ? cs.secondaryContainer
                          : isTourHighlighted
                          ? cs.primary.withAlpha((0.08 * 255).round())
                          : Colors.transparent,
                      borderRadius: AppTokens.borderRadiusAll,
                    ),
                    // ui-lint: allow UIL-003 — השם הנגיש הוא התווית שמתחת (MergeSemantics)
                    child: IconButton(
                      key: tourTargetKey,
                      onPressed: onTap,
                      icon: iconWidget,
                      style: IconButton.styleFrom(
                        backgroundColor: Colors.transparent,
                        shape: RoundedRectangleBorder(
                          borderRadius: AppTokens.borderRadiusAll,
                        ),
                        padding: compact || iconOnly ? EdgeInsets.zero : null,
                        minimumSize: compactLabelled
                            ? const Size(
                                _compactIndicatorWidth,
                                _compactIndicatorHeight,
                              )
                            : Size(
                                iconOnly
                                    ? _compactIndicatorWidth
                                    : _indicatorWidth,
                                25,
                              ),
                        // שטח הלחיצה הוא הפריט כולו, עם התווית.
                        tapTargetSize: compactLabelled
                            ? MaterialTapTargetSize.shrinkWrap
                            : null,
                      ),
                    ),
                  ),
                ),
                if (!iconOnly) ...[
                  SizedBox(height: compact ? _compactLabelGap : _labelGap),
                  // ── תווית ──────────────────────────────────────────────────
                  AnimatedDefaultTextStyle(
                    duration: AppMotion.duration(context, AppTokens.animNormal),
                    curve: Curves.easeInOutCubicEmphasized,
                    style: labelStyle,
                    child: labelText,
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
    // במצומצם הכפתור נמוך מיעד הלחיצה (§2.5.6), ולכן כל הפריט לחיץ, גם
    // התווית, ובאייקונים בלבד גם הרווח שבין הכפתורים. המעטפת נשארת בעץ בכל צפיפות: בלעדיה הכפתור נבנה מחדש כשהצפיפות
    // מתחלפת ("אוטומטי" בגובה 480), והמיקוד במקלדת הולך לאיבוד.
    return GestureDetector(
      behavior: wholeItemTaps ? HitTestBehavior.opaque : null,
      excludeFromSemantics: true,
      onTap: wholeItemTaps ? onTap : null,
      child: item,
    );
  }

  Widget _buildIcon(IconData icon, Color color) {
    if (icon.fontPackage == OtzariaIcons.fontPackage) {
      return Icon(
        icon,
        key: ValueKey<bool>(isSelected),
        size: 24,
        color: color,
      );
    }
    return RtlIcon(
      icon,
      key: ValueKey<bool>(isSelected),
      size: 24,
      color: color,
    );
  }
}

/// ממקם את הטולטיפ מחוץ לסרגל, בצד התוכן ([rtl]: משמאל לו), ממורכז אנכית
/// על הכפתור.
Offset _besideRailPosition(
  TooltipPositionContext position, {
  required double railWidth,
  required bool rtl,
}) {
  final size = position.tooltipSize;
  final x = rtl
      ? position.target.dx - railWidth / 2 - size.width
      : position.target.dx + railWidth / 2;
  final y = position.target.dy - size.height / 2;
  return Offset(
    x.clamp(0.0, max(0.0, position.overlaySize.width - size.width)),
    y.clamp(0.0, max(0.0, position.overlaySize.height - size.height)),
  );
}
