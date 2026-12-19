import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/material.dart';
import 'package:otzaria/theme/theme_exports.dart';

/// טבעת התקדמות: אחוז בתוך הטבעת, או וי כשההתקדמות הושלמה, והשם (אם יש)
/// מתחתיה. משמשת את מחזורי כרטיס הספר ואת סיכומי הקטגוריה.
class ProgressRing extends StatelessWidget {
  final String? label;
  final double progress;

  /// הטקסט שבתוך הטבעת; ברירת המחדל היא האחוז המעוגל.
  final String? percentLabel;

  const ProgressRing({
    super.key,
    this.label,
    required this.progress,
    this.percentLabel,
  });

  static const double _size = 38;

  /// מתחת לרוחב הזה שם מחזור שהושלם אינו מוצג מתחת לטבעת, כדי שארבע
  /// טבעות יישארו קריאות בכרטיס צר; השם נשאר בטולטיפ.
  static const double _labelMinWidth = 52;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final completed = progress >= 1.0;
    return LayoutBuilder(
      builder: (context, constraints) {
        final size = constraints.maxWidth < _size + 4
            ? constraints.maxWidth - 4
            : _size;
        final label = this.label;
        final showLabel =
            label != null &&
            (!completed || constraints.maxWidth >= _labelMinWidth);
        // השם גלוי מתחת לטבעת — טולטיפ רק כשהוא מוסתר בכרטיס צר.
        final ring = Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: size,
              height: size,
              child: completed
                  ? DecoratedBox(
                      decoration: BoxDecoration(
                        color: cs.primaryContainer,
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        FluentIcons.checkmark_24_regular,
                        size: 20,
                        color: cs.onPrimaryContainer,
                      ),
                    )
                  : Stack(
                      fit: StackFit.expand,
                      children: [
                        CircularProgressIndicator(
                          value: progress,
                          strokeWidth: 4,
                          backgroundColor: cs.onSurface.withValues(
                            alpha: 0.08,
                          ),
                        ),
                        Center(
                          child: Text(
                            percentLabel ?? '${(progress * 100).round()}%',
                            style: TextStyle(
                              fontSize: AppTokens.fontSM - 2,
                              fontWeight: FontWeight.w600,
                              color: cs.onSurface,
                            ),
                          ),
                        ),
                      ],
                    ),
            ),
            if (showLabel) ...[
              const SizedBox(height: AppTokens.spaceXS),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  label,
                  maxLines: 1,
                  style: TextStyle(
                    fontSize: AppTokens.fontSM,
                    color: completed ? cs.onSurfaceVariant : cs.onSurface,
                    fontWeight: completed ? FontWeight.normal : FontWeight.w600,
                  ),
                ),
              ),
            ],
          ],
        );
        return showLabel || label == null
            ? ring
            : Tooltip(message: label, child: ring);
      },
    );
  }
}
