import 'package:flutter/material.dart';
import 'package:otzaria/navigation/side_panels/side_panels_controller.dart';
import 'package:otzaria/theme/app_density.dart';
import 'package:otzaria/theme/app_tokens.dart';
import 'package:otzaria/widgets/dialogs/app_dialog_header.dart';

/// מבנה אחיד לתוכן חלונית: רצועת כותרת, גוף שממלא את הגובה, ותחתית קבועה.
class SidePanelFrame extends StatelessWidget {
  const SidePanelFrame({
    super.key,
    required this.icon,
    required this.title,
    required this.child,
    this.subtitle,
    this.trailing,
    this.footer,
    this.surfaceKey,
  });

  final IconData icon;
  final String title;
  final String? subtitle;

  /// לחצני אייקון בין הכותרת לכפתור הסגירה.
  final Widget? trailing;

  final Widget child;

  /// שורת פעולות שנשארת גלויה כשהגוף נגלל.
  final Widget? footer;

  /// מפתח למשטח החלונית, לסימון בסיור.
  final Key? surfaceKey;

  @override
  Widget build(BuildContext context) {
    final footer = this.footer;
    final density = AppDensity.of(context);
    return Semantics(
      key: surfaceKey,
      container: true,
      explicitChildNodes: true,
      label: title,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppDialogHeader(
            icon: icon,
            title: title,
            titleMaxLines: 1,
            subtitle: subtitle,
            subtitleMaxLines: 1,
            trailing: trailing,
            stackTrailingWhenCompact: false,
            compact: true,
            onClose: () => SidePanelScope.closeSurface(context),
          ),
          Expanded(child: child),
          if (footer != null)
            DecoratedBox(
              decoration: BoxDecoration(
                border: Border(
                  top: BorderSide(
                    color: Theme.of(context).colorScheme.outlineVariant,
                    width: AppTokens.borderThin,
                  ),
                ),
              ),
              child: Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: density.panelPadding,
                  vertical: density.spacing(AppTokens.spaceSM),
                ),
                child: footer,
              ),
            ),
        ],
      ),
    );
  }
}
