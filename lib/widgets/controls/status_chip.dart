import 'package:flutter/material.dart';
import 'package:otzaria/theme/app_surfaces.dart';
import 'package:otzaria/theme/app_tokens.dart';
import 'package:otzaria/widgets/controls/contained_tooltip.dart';

/// גוון הגלולה: [primary] כברירת מחדל, [error] לכשל.
enum StatusChipTone { primary, error }

/// "גלולת מצב" לחיצה בשורת הכותרת (עדכון זמין, מוריד, מוכן להתקנה):
/// משטח secondaryContainer בלי מסגרת, אייקון ב-primary ותווית w600, כדי
/// שתשתלב בשורת הכותרת ליד הכפתורים השקופים.
///
/// [tone] [StatusChipTone.error] צובע במשטח וגבול השגיאה של ערכת הנושא.
/// [onPressed] null מצייר את הגלולה מושבתת. [icon] הוא Widget כדי שאפשר יהיה
/// להעביר מחוון התקדמות במקום אייקון.
class StatusChip extends StatelessWidget {
  const StatusChip({
    super.key,
    required this.icon,
    required this.label,
    required this.onPressed,
    required this.tooltip,
    this.tone = StatusChipTone.primary,
  }) : busy = false;

  /// מצב פעיל שאינו פעולה (למשל "מוריד..."): אותם צבעים כמו גלולה לחיצה,
  /// בלי ריחוף ובלי הכרזה ככפתור; קורא מסך קורא את התווית כטקסט.
  const StatusChip.busy({
    super.key,
    required this.icon,
    required this.label,
    required this.tooltip,
  }) : onPressed = null,
       busy = true,
       tone = StatusChipTone.primary;

  final Widget icon;
  final String label;
  final VoidCallback? onPressed;
  final String tooltip;
  final bool busy;
  final StatusChipTone tone;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final (container, border, onContainer, iconColor) = switch (tone) {
      StatusChipTone.primary => (
        cs.secondaryContainer,
        BorderSide.none,
        cs.onSecondaryContainer,
        AppSurfaces.onSelectedTheme(theme).colorScheme.primary,
      ),
      StatusChipTone.error => (
        cs.errorContainer,
        BorderSide(color: cs.error),
        cs.onErrorContainer,
        cs.onErrorContainer,
      ),
    };
    final Widget button = TextButton.icon(
      onPressed: onPressed,
      // הצבע והמסגרת על הכפתור עצמו: במגע שטח הלחיצה 48 (ערכת הנושא)
      // סביב אותו צ'יפ בגובה 32.
      style: TextButton.styleFrom(
        backgroundColor: container,
        disabledBackgroundColor: container,
        shape: RoundedRectangleBorder(
          borderRadius: AppTokens.borderRadiusAll,
          side: border,
        ),
        foregroundColor: onContainer,
        iconColor: iconColor,
        textStyle: theme.textTheme.labelLarge?.copyWith(
          fontWeight: FontWeight.w600,
        ),
        disabledForegroundColor: busy ? onContainer : null,
        disabledIconColor: busy ? iconColor : null,
        minimumSize: const Size(0, 32),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      ),
      icon: icon,
      label: Text(label),
    );
    // טולטיפ שחוזר על התווית הגלויה מיותר.
    final repeatsLabel = tooltipRepeatsLabel(tooltip, label);
    final chip = repeatsLabel
        ? button
        : Tooltip(message: tooltip, child: button);
    if (!busy) return chip;
    return Semantics(
      container: true,
      label: label,
      hint: repeatsLabel ? null : tooltip,
      excludeSemantics: true,
      child: chip,
    );
  }
}
