// lib/widgets/controls/shortcut_tooltip.dart
// Tooltip של פקד שהשם שלו לא כתוב עליו: השם, ומתחתיו קיצור המקשים.

import 'package:flutter/material.dart';

/// השם והקיצור בשורה אחת, "הדפסה (CTRL + P)": לקורא מסך ולפריט בתפריט.
String labelWithShortcut(String label, String shortcut) =>
    shortcut.isEmpty ? label : '$label ($shortcut)';

/// בלון בשתי שורות: [label] מודגש מעט, ומתחתיו [shortcut] קטן ובהיר יותר.
/// בלי קיצור מוצג השם לבדו, באותו סגנון.
///
/// לכפתור אייקון מעבירים `shortcut` ל-`AppIconButton` או ל-`BarButton.icon`,
/// והם עוטפים בבלון הזה.
class ShortcutTooltip extends StatelessWidget {
  final String label;
  final String shortcut;

  /// מה שקורא המסך מקבל כ-tooltip, על צומת אחד עם [child]. null — הפקד מוסר
  /// את השם ואת הקיצור בעצמו, והבלון אינו נכנס לסמנטיקה.
  final String? semanticsTooltip;

  /// ראה [Tooltip.preferBelow].
  final bool? preferBelow;

  /// ראה [Tooltip.verticalOffset].
  final double? verticalOffset;

  /// ראה [Tooltip.positionDelegate].
  final TooltipPositionDelegate? positionDelegate;
  final Widget child;

  const ShortcutTooltip({
    super.key,
    required this.label,
    this.shortcut = '',
    this.semanticsTooltip,
    this.preferBelow,
    this.verticalOffset,
    this.positionDelegate,
    required this.child,
  });

  /// [button] עם הבלון, או כמות שהוא כש-[shortcut] הוא null ([button] מקבל אז
  /// `tooltip` רגיל: ראה [buttonTooltip]).
  ///
  /// כפתור שהקיצור שלו בא והולך מעביר ריק ולא null: העטיפה נשארת, והמיקוד
  /// במקלדת לא הולך לאיבוד כשהקיצור משתנה.
  static Widget wrapButton({
    required String label,
    required String? shortcut,
    required Widget button,
  }) => shortcut == null
      ? button
      : ShortcutTooltip(
          label: label,
          shortcut: shortcut,
          semanticsTooltip: labelWithShortcut(label, shortcut),
          child: button,
        );

  /// הערך של `IconButton.tooltip` בתוך [wrapButton].
  static String? buttonTooltip(String? label, String? shortcut) =>
      shortcut == null ? label : null;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tooltip = Tooltip(
      richMessage: TextSpan(
        children: [
          TextSpan(
            text: label,
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
          if (shortcut.isNotEmpty)
            TextSpan(
              text: '\n$shortcut',
              style: TextStyle(
                fontSize: theme.textTheme.labelSmall?.fontSize,
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
        ],
      ),
      excludeFromSemantics: true,
      preferBelow: preferBelow,
      verticalOffset: verticalOffset,
      positionDelegate: positionDelegate,
      child: child,
    );
    if (semanticsTooltip == null) return tooltip;
    // צומת אחד לכפתור ולעוגן הבלון: עוגן שמתמזג לצומת שמעליו עלול להישמט,
    // ואז Windows קורס (issue #1399).
    return MergeSemantics(
      child: Semantics(tooltip: semanticsTooltip, child: tooltip),
    );
  }
}
