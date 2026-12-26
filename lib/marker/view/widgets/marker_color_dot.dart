import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/material.dart';
import 'package:otzaria/theme/app_tokens.dart';

/// עיגול בצבע סימון. הצבע הוא תוכן של המשתמש (DD-24), לא צבע ממשק.
class MarkerColorDot extends StatelessWidget {
  const MarkerColorDot(this.color, {super.key, this.size = AppTokens.iconSM});

  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: Icon(FluentIcons.circle_24_filled, color: color, size: size),
  );
}

/// תווית של צבע בתפריט: עיגול, שם, וסימן וי ליד הצבע הנוכחי.
class MarkerColorLabel extends StatelessWidget {
  const MarkerColorLabel({
    super.key,
    required this.color,
    required this.label,
    this.current = false,
  });

  final Color color;
  final String label;
  final bool current;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      MarkerColorDot(color),
      const SizedBox(width: AppTokens.spaceSM),
      Flexible(child: Text(label, overflow: TextOverflow.ellipsis)),
      if (current) ...[
        const SizedBox(width: AppTokens.spaceSM),
        Icon(
          FluentIcons.checkmark_24_regular,
          size: AppTokens.iconSM,
          semanticLabel: 'הצבע הנוכחי',
        ),
      ],
    ],
  );
}
