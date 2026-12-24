// lib/widgets/controls/shortcut_tooltip.dart
// Tooltip של פקד שהשם שלו לא כתוב עליו: השם, ומתחתיו קיצור המקשים.

import 'package:flutter/material.dart';

/// בלון בשתי שורות: [label] מודגש מעט, ומתחתיו [shortcut] קטן ובהיר יותר.
/// בלי קיצור מוצג השם לבדו, באותו סגנון.
///
/// הבלון אינו נכנס לסמנטיקה: הפקד מוסר לקורא המסך את השם ואת הקיצור בעצמו.
class ShortcutTooltip extends StatelessWidget {
  final String label;
  final String shortcut;

  /// ראה [Tooltip.verticalOffset].
  final double? verticalOffset;

  /// ראה [Tooltip.positionDelegate].
  final TooltipPositionDelegate? positionDelegate;
  final Widget child;

  const ShortcutTooltip({
    super.key,
    required this.label,
    this.shortcut = '',
    this.verticalOffset,
    this.positionDelegate,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Tooltip(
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
      preferBelow: false,
      verticalOffset: verticalOffset,
      positionDelegate: positionDelegate,
      child: child,
    );
  }
}
