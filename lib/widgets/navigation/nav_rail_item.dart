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

import 'package:flutter/material.dart';
import 'package:otzaria_icons/otzaria_icons.dart';
import 'package:otzaria/theme/app_tokens.dart';
import 'package:otzaria/theme/layout_tokens.dart';
import 'package:otzaria/widgets/controls/contained_tooltip.dart';
import 'package:otzaria/widgets/misc/rtl_icon.dart';
import 'package:otzaria/theme/app_motion.dart';

class NavRailItem extends StatelessWidget {
  /// רוחב הפריט במצב רגיל ובמצב קומפקטי. ה-SizedBox העוטף את הסרגל חייב
  /// להשתמש באותו ערך, אחרת ייווצר overflow בין רוחב הסרגל לרוחב הפריטים.
  static const double width = LayoutConstraints.navRailWidth;
  static const double compactWidth = LayoutConstraints.navRailWidthCompact;

  /// רוחב מינימלי לאינדיקטור הבחירה (ה-pill) — מצטמצם במצב קומפקטי כדי
  /// לשמור על יחס שוליים דומה לרוחב הסרגל.
  static const double _indicatorWidth = 56;
  static const double _compactIndicatorWidth = 40;

  /// הרווח בין הכפתור לתווית שמתחתיו.
  static const double _labelGap = 2;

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
  /// לא מוצג.
  final String? tooltip;

  /// האם להדגיש את הפריט בגלל סיור מודרך
  final bool isTourHighlighted;

  /// מפתח לאזור המדויק שמסומן בסיור המודרך.
  final Key? tourTargetKey;

  /// מפתח לפריט הניווט כולו, כולל התווית.
  final Key? tourItemKey;

  /// מצמצם את רוחב הפריט ([compactWidth] במקום [width]).
  final bool compact;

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
  }) : assert(
         icon != null || imageAsset != null,
         'NavRailItem requires either icon or imageAsset',
       );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;

    final iconColor = isSelected
        ? cs.onSecondaryContainer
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

    final railWidth = compact ? compactWidth : width;

    // טולטיפ שחוזר על התווית שמתחת לאייקון מיותר.
    if (!tooltipRepeatsLabel(tooltip, label)) {
      final confineToRail = theme.platform == TargetPlatform.windows;
      // מרכז הפריט (אייקון ותווית) נמוך ממרכז האייקון בחצי הרווח והתווית.
      final labelStyle = theme.textTheme.labelSmall!;
      final itemCenterShift =
          (_labelGap +
              MediaQuery.textScalerOf(context).scale(labelStyle.fontSize!) *
                  (labelStyle.height ?? 1)) /
          2;
      iconWidget = Tooltip(
        message: tooltip!,
        preferBelow: false,
        textAlign: confineToRail ? TextAlign.center : null,
        constraints: confineToRail
            ? BoxConstraints(maxWidth: railWidth - AppTokens.spaceXS)
            : null,
        // השוליים והריפוד הרגילים השאירו לטקסט 16px בסרגל המצומצם, והקיצור
        // נשבר תו אחר תו (#7333). גודל bodySmall (12, ברירת המחדל של Flutter
        // בדסקטופ), כדי שהקיצור יישבר לכל היותר לשלוש שורות ולא יגיע לשכנים.
        margin: confineToRail ? EdgeInsets.zero : null,
        textStyle: confineToRail
            ? TooltipTheme.of(
                    context,
                  ).textStyle
                  ?.copyWith(fontSize: theme.textTheme.bodySmall?.fontSize)
            : null,
        padding: confineToRail
            ? const EdgeInsets.symmetric(
                horizontal: AppTokens.space2XS,
                vertical: AppTokens.spaceXS,
              )
            : null,
        positionDelegate: confineToRail
            ? (position) => _railTooltipPosition(
                position,
                railWidth: railWidth,
                centerY: position.target.dy + itemCenterShift,
              )
            : null,
        child: iconWidget,
      );
    }

    return SizedBox(
      key: tourItemKey,
      width: railWidth,
      child: Padding(
        padding: EdgeInsets.symmetric(
          vertical: compact ? AppTokens.space2XS : AppTokens.spaceXS,
        ),
        // התווית שמתחת לכפתור היא שמו הנגיש; ה-tooltip הוא קיצור המקשים.
        child: MergeSemantics(
          child: Semantics(
            selected: isSelected,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                // ── Active Indicator ────────────────────────────────────────
                AnimatedScale(
                  scale: isSelected ? 1.0 : 0.95,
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
                        minimumSize: Size(
                          compact ? _compactIndicatorWidth : _indicatorWidth,
                          25,
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: _labelGap),
                // ── תווית ──────────────────────────────────────────────────
                AnimatedDefaultTextStyle(
                  duration: AppMotion.duration(context, AppTokens.animNormal),
                  curve: Curves.easeInOutCubicEmphasized,
                  style: Theme.of(context).textTheme.labelSmall!.copyWith(
                    color: isSelected
                        ? cs.onSecondaryContainer
                        : isTourHighlighted
                        ? cs.primary
                        : cs.onSurfaceVariant,
                    fontWeight: isTourHighlighted
                        ? FontWeight.bold
                        : FontWeight.normal,
                  ),
                  child: Text(
                    label,
                    textAlign: TextAlign.center,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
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

/// ממקם את הטולטיפ בתוך רוחב סרגל הניווט כדי שלא יגלוש לשטח התוסף (WebView HWND).
/// ברוחב הסרגל הקיצור נשבר לכמה שורות, ולכן הבלון ממורכז על הפריט עצמו
/// ([centerY]) — מעליו או מתחתיו הוא הסתיר את הפריט השכן (#7333).
Offset _railTooltipPosition(
  TooltipPositionContext position, {
  required double railWidth,
  required double centerY,
}) {
  final railLeft = (position.target.dx - railWidth / 2).clamp(
    0.0,
    (position.overlaySize.width - railWidth).clamp(0.0, double.infinity),
  );
  final railRight = (railLeft + railWidth).clamp(
    0.0,
    position.overlaySize.width,
  );
  final maxX = (railRight - position.tooltipSize.width).clamp(
    railLeft,
    railRight,
  );
  final x = (position.target.dx - position.tooltipSize.width / 2).clamp(
    railLeft,
    maxX,
  );
  final y = (centerY - position.tooltipSize.height / 2).clamp(
    0.0,
    (position.overlaySize.height - position.tooltipSize.height).clamp(
      0.0,
      double.infinity,
    ),
  );
  return Offset(x, y);
}
