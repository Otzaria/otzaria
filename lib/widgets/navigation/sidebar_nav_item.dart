// SidebarNavItem — פריט ניווט לסיידבר בסגנון Material 3.

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:otzaria/theme/app_surfaces.dart';
import 'package:otzaria/theme/app_tokens.dart';
import 'package:otzaria/widgets/misc/rtl_icon.dart';
import 'package:otzaria/theme/app_motion.dart';

class SidebarNavItem extends StatelessWidget {
  /// אייקון רגיל (כשלא נבחר) — חובה אם לא מסופק [imageAsset]
  final IconData? icon;

  /// אייקון filled (כשנבחר) — אופציונלי; אם null משתמש ב-[icon]
  final IconData? iconFilled;

  /// נתיב לאסט אייקון (חלופה ל-[icon]) — למשל 'assets/icon/foo.png'
  final String? imageAsset;

  /// טקסט התווית
  final String label;

  /// האם פריט זה נבחר כרגע
  final bool isSelected;

  /// Callback בעת לחיצה
  final VoidCallback onTap;

  /// ריפוד אנכי (ברירת מחדל: 2)
  final double verticalPadding;

  const SidebarNavItem({
    super.key,
    this.icon,
    this.iconFilled,
    this.imageAsset,
    required this.label,
    required this.isSelected,
    required this.onTap,
    this.verticalPadding = 2,
  }) : assert(
         icon != null || imageAsset != null,
         'SidebarNavItem: חייב לספק icon או imageAsset',
       );

  static const double _horizontalPadding = 14;
  static const double _verticalPadding = 10;
  static const double _iconSize = 20;
  static const double _iconGap = 10;
  static const double _fontSize = 14;

  /// הרוחב שבו כל אחת מ-[labels] נכנסת בשורה אחת, גם כשהיא נבחרת ומודגשת.
  static double widthFor(BuildContext context, List<String> labels) {
    // כמו בבנייה: הסגנון של הפריט אינו יורש מהסביבה, גם לא את הגופן.
    const style = TextStyle(fontSize: _fontSize, fontWeight: FontWeight.bold);
    var widest = 0.0;
    for (final label in labels) {
      final painter = TextPainter(
        text: TextSpan(text: label, style: style),
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
        maxLines: 1,
      )..layout();
      widest = math.max(widest, painter.width);
      painter.dispose();
    }
    return (widest + 2 * _horizontalPadding + _iconSize + _iconGap)
        .ceilToDouble();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    final iconColor = isSelected
        ? cs.onSecondaryContainer
        : cs.onSurfaceVariant;

    // ── בניית ווידג'ט האייקון ──────────────────────────────────────────────
    final Widget iconWidget = imageAsset != null
        ? ImageIcon(AssetImage(imageAsset!), size: _iconSize, color: iconColor)
        : AnimatedSwitcher(
            duration: AppMotion.duration(context, AppTokens.animPanelOpacity),
            switchInCurve: Curves.easeInOut,
            switchOutCurve: Curves.easeInOut,
            transitionBuilder: (child, animation) => FadeTransition(
              opacity: animation,
              child: ScaleTransition(scale: animation, child: child),
            ),
            child: RtlIcon(
              isSelected && iconFilled != null ? iconFilled! : icon!,
              key: ValueKey<bool>(isSelected),
              size: _iconSize,
              color: iconColor,
            ),
          );

    return Padding(
      padding: EdgeInsets.symmetric(vertical: verticalPadding),
      child: Semantics(
        selected: isSelected,
        child: Material(
          color: isSelected ? AppSurfaces.selectedRow(cs) : Colors.transparent,
          borderRadius: AppTokens.borderRadiusAll,
          child: InkWell(
            onTap: onTap,
            borderRadius: AppTokens.borderRadiusAll,
            hoverColor: AppSurfaces.hoverRow(cs),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: _horizontalPadding,
                vertical: _verticalPadding,
              ),
              child: Row(
                children: [
                  iconWidget,
                  const SizedBox(width: _iconGap),
                  Expanded(
                    child: AnimatedDefaultTextStyle(
                      duration: AppMotion.duration(
                        context,
                        AppTokens.animPanelOpacity,
                      ),
                      style: TextStyle(
                        fontSize: _fontSize,
                        fontWeight: isSelected
                            ? FontWeight.bold
                            : FontWeight.normal,
                        color: isSelected
                            ? AppSurfaces.onSelectedRow(cs)
                            : cs.onSurfaceVariant,
                      ),
                      child: Text(
                        label,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
