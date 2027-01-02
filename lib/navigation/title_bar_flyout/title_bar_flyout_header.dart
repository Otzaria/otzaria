import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/material.dart';
import 'package:otzaria/navigation/title_bar_flyout/title_bar_flyout_controller.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/widgets/controls/app_icon_button.dart';

/// איך החלונית מוצגת, לתוכן שלה.
class TitleBarFlyoutScope extends InheritedWidget {
  const TitleBarFlyoutScope({
    super.key,
    required this.isDocked,
    required this.canPin,
    required super.child,
  });

  /// עמודה בגובה החלון, להבדיל מחלונית צפה שגובהה לפי התוכן.
  final bool isDocked;

  /// יש בחלון מקום לעמודה.
  final bool canPin;

  static TitleBarFlyoutScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<TitleBarFlyoutScope>();

  @override
  bool updateShouldNotify(TitleBarFlyoutScope oldWidget) =>
      isDocked != oldWidget.isDocked || canPin != oldWidget.canPin;
}

/// שורת הכותרת של חלונית: שם, הפעולות שלה ([actions]), נעיצה, וכשהיא נעוצה —
/// גם סגירה.
class TitleBarFlyoutHeader extends StatelessWidget {
  const TitleBarFlyoutHeader({
    super.key,
    required this.title,
    this.actions = const [],
  });

  final String title;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final controller = TitleBarFlyoutController.of(context);
    final scope = TitleBarFlyoutScope.maybeOf(context);
    final docked = scope?.isDocked ?? false;
    final density = AppDensity.of(context);
    return Padding(
      padding: EdgeInsetsDirectional.fromSTEB(
        AppTokens.spaceMD,
        density.spacing(AppTokens.spaceSM),
        AppTokens.spaceSM,
        density.spacing(AppTokens.spaceXS),
      ),
      child: Row(
        children: [
          Expanded(
            child: Semantics(
              header: true,
              child: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
          ...actions,
          if (scope?.canPin ?? false)
            TitleBarFlyoutButton(
              icon: docked
                  ? FluentIcons.pin_24_filled
                  : FluentIcons.pin_24_regular,
              isSelected: docked,
              tooltip: context.settingsText(
                docked ? 'ביטול הנעיצה' : 'נעיצה לצד הטקסט',
              ),
              onPressed: controller.togglePin,
            ),
          if (docked)
            TitleBarFlyoutButton(
              icon: FluentIcons.dismiss_24_regular,
              tooltip: context.settingsText('סגור'),
              onPressed: controller.close,
            ),
        ],
      ),
    );
  }
}

/// כפתור בכותרת החלונית.
class TitleBarFlyoutButton extends StatelessWidget {
  const TitleBarFlyoutButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.isSelected,
  });

  static const double extent = AppTokens.spaceXL;

  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;
  final bool? isSelected;

  @override
  Widget build(BuildContext context) => AppIconButton(
    icon: Icon(icon),
    tooltip: tooltip,
    onPressed: onPressed,
    isSelected: isSelected,
    size: AppIconButtonSize.medium,
    extent: extent,
  );
}
