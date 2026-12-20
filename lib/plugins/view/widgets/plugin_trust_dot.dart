import 'package:flutter/material.dart';
import 'package:otzaria/plugins/models/plugin_store_trust.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/theme/theme_exports.dart';

/// נקודה קטנה ליד תוסף: ירוקה למאומת, אדומה לתוכן תורני שנכתב בבינה
/// מלאכותית ולא אומת. בלי סימון אין נקודה.
class PluginTrustDot extends StatelessWidget {
  static const double size = 8;

  final PluginTrustMark mark;

  const PluginTrustDot({super.key, required this.mark});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final (color, label) = switch (mark) {
      PluginTrustMark.verified => (
        AppSurfaces.pluginVerifiedMark(context),
        context.settingsText(
          'התוסף פותח על ידי מפתחים עצמאיים ללא קשר לאוצריא, אבל עבר בדיקה ואישור על ידי צוות אוצריא.',
        ),
      ),
      PluginTrustMark.aiUnverified => (
        AppSurfaces.pluginAiContentMark(cs),
        context.settingsText('תוכן תורני שנכתב בבינה מלאכותית ולא אומת'),
      ),
      PluginTrustMark.none => (null, null),
    };
    if (color == null || label == null) return const SizedBox.shrink();
    return Semantics(
      label: label,
      excludeSemantics: true,
      child: Tooltip(
        message: label,
        excludeFromSemantics: true,
        // הריפוד מגדיל את שטח הריחוף, שהנקודה עצמה קטנה מדי בשבילו.
        child: Padding(
          padding: const EdgeInsets.all(AppTokens.space2XS),
          child: SizedBox.square(
            dimension: size,
            child: DecoratedBox(
              decoration: BoxDecoration(color: color, shape: BoxShape.circle),
            ),
          ),
        ),
      ),
    );
  }
}
