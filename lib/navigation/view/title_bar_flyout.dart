import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/material.dart';
import 'package:otzaria/bookmarks/view/bookmark_screen.dart';
import 'package:otzaria/history/view/history_screen.dart';
import 'package:otzaria/navigation/title_bar_flyout_controller.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/widgets/controls/app_icon_button.dart';
import 'package:otzaria/widgets/dialogs/dialog_panel_scope.dart';
import 'package:otzaria/workspaces/view/workspace_switcher_dialog.dart';

/// רוחב החלונית הצפה, וגובהה המרבי.
const double kTitleBarFlyoutWidth = 384;
const double kTitleBarFlyoutMaxHeight = 640;

/// עד רוחב זה אין מקום לעמודה נעוצה, ומעל [_kWideDockWindow] היא רחבה יותר.
const double _kMinDockWindow = 760;
const double _kWideDockWindow = 1200;

/// רוחב העמודה כשהחלונית נעוצה, לפי רוחב החלון. null — החלון צר מכדי לנעוץ.
double? titleBarFlyoutDockWidth(double windowWidth) {
  if (windowWidth <= _kMinDockWindow) return null;
  return windowWidth > _kWideDockWindow ? 340 : 290;
}

/// תוכן חלונית ההיסטוריה, הסימניות או שולחנות העבודה: אותם דיאלוגים, בתצוגה
/// צפופה ועם כפתורי נעיצה וסגירה.
class TitleBarFlyoutContent extends StatelessWidget {
  const TitleBarFlyoutContent({
    super.key,
    required this.kind,
    required this.pinned,
    required this.docked,
    required this.canPin,
    required this.onClose,
    required this.onTogglePin,
  });

  final TitleBarFlyoutKind kind;
  final bool pinned;

  /// עמודה לצד הטקסט (ממלאת את הגובה), להבדיל מחלונית צפה.
  final bool docked;
  final bool canPin;
  final VoidCallback onClose;
  final VoidCallback onTogglePin;

  @override
  Widget build(BuildContext context) {
    return DialogPanelScope(
      // בחלונית נעוצה פתיחת פריט משאירה אותה פתוחה.
      close: pinned ? _keepOpen : onClose,
      headerClose: onClose,
      showClose: pinned,
      compactList: true,
      shrinkToContent: !docked,
      headerActions: [
        if (canPin)
          AppIconButton(
            size: AppIconButtonSize.medium,
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            icon: Icon(
              pinned ? FluentIcons.pin_24_filled : FluentIcons.pin_24_regular,
            ),
            isSelected: pinned,
            tooltip: context.settingsText(
              pinned ? 'ביטול הנעיצה' : 'נעיצה לצד הטקסט',
            ),
            onPressed: onTogglePin,
          ),
      ],
      child: switch (kind) {
        TitleBarFlyoutKind.history => const HistoryDialog(),
        TitleBarFlyoutKind.bookmarks => const BookmarksDialog(),
        TitleBarFlyoutKind.workspaces => const WorkspaceSwitcherDialog(),
      },
    );
  }

  static void _keepOpen() {}
}

/// מיקום החלונית הצפה: מתחת לכפתור שפתח אותה, בתוך גבולות החלון.
class TitleBarFlyoutLayout extends SingleChildLayoutDelegate {
  const TitleBarFlyoutLayout({required this.anchorRight, required this.top});

  /// הקצה הימני של הכפתור בקואורדינטות האזור; null — ממורכז.
  final double? anchorRight;
  final double top;

  static const double _margin = AppTokens.spaceSM;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) {
    final width = (constraints.maxWidth - 2 * _margin).clamp(
      0.0,
      kTitleBarFlyoutWidth,
    );
    final height = (constraints.maxHeight - top - _margin).clamp(
      0.0,
      kTitleBarFlyoutMaxHeight,
    );
    return BoxConstraints(
      minWidth: width,
      maxWidth: width,
      maxHeight: height,
    );
  }

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    final right = anchorRight ?? (size.width + childSize.width) / 2;
    final maxLeft = size.width - childSize.width - _margin;
    final left = (right - childSize.width).clamp(
      _margin,
      maxLeft < _margin ? _margin : maxLeft,
    );
    return Offset(left, top);
  }

  @override
  bool shouldRelayout(TitleBarFlyoutLayout oldDelegate) =>
      anchorRight != oldDelegate.anchorRight || top != oldDelegate.top;
}
