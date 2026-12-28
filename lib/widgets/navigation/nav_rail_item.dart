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
import 'package:otzaria/widgets/text/overflow_tooltip_text.dart';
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
    final cs = Theme.of(context).colorScheme;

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
    if (!repeatsLabel || labelTruncated) {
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
          vertical: AppTokens.spaceXS,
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
                        padding: compact ? EdgeInsets.zero : null,
                        minimumSize: compact
                            ? const Size(
                                _compactIndicatorWidth,
                                _compactIndicatorHeight,
                              )
                            : const Size(_indicatorWidth, 25),
                        // שטח הלחיצה הוא הפריט כולו, עם התווית.
                        tapTargetSize: compact
                            ? MaterialTapTargetSize.shrinkWrap
                            : null,
                      ),
                    ),
                  ),
                ),
                SizedBox(height: compact ? _compactLabelGap : _labelGap),
                // ── תווית ──────────────────────────────────────────────────
                AnimatedDefaultTextStyle(
                  duration: AppMotion.duration(context, AppTokens.animNormal),
                  curve: Curves.easeInOutCubicEmphasized,
                  style: labelStyle,
                  child: labelText,
                ),
              ],
            ),
          ),
        ),
      ),
    );
    // במצומצם הכפתור נמוך מיעד הלחיצה (§2.5.6), ולכן כל הפריט לחיץ, גם
    // התווית. המעטפת נשארת בעץ בכל צפיפות: בלעדיה הכפתור נבנה מחדש כשהצפיפות
    // מתחלפת ("אוטומטי" בגובה 480), והמיקוד במקלדת הולך לאיבוד.
    return GestureDetector(
      behavior: compact ? HitTestBehavior.opaque : null,
      excludeFromSemantics: true,
      onTap: compact ? onTap : null,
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
