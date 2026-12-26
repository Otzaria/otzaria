import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/material.dart';
import 'package:otzaria/shortcuts/shortcut_helper.dart';
import 'package:otzaria/shortcuts/shortcut_validator.dart';
import 'package:otzaria/widgets/navigation/responsive_action_bar.dart';

/// At width fit the next action fits the whole page; otherwise it fits width.
bool bookViewNextFitIsPage({required double zoom, required double widthZoom}) =>
    (zoom - widthZoom).abs() <= widthZoom * 0.01;

({IconData icon, String tooltip, String shortcut}) bookViewFitButtonVisual({
  required bool nextIsPage,
  String Function(String)? translate,
}) {
  final label = nextIsPage ? 'התאם לעמוד שלם' : 'התאם לרוחב';
  return (
    icon: nextIsPage
        ? FluentIcons.arrow_autofit_height_24_regular
        : FluentIcons.arrow_autofit_width_24_regular,
    tooltip: translate?.call(label) ?? label,
    shortcut: ShortcutValidator.displayShortcut(
      ShortcutValidator.fitPdfViewKey,
    ),
  );
}

bool bookViewMatchesFitShortcut(KeyEvent event) {
  final shortcut = ShortcutValidator.getShortcutValue(
    ShortcutValidator.fitPdfViewKey,
  );
  return shortcut != null &&
      shortcut.isNotEmpty &&
      ShortcutHelper.matchesShortcut(event, shortcut);
}

/// Shared toolbar and overflow action for PDF and fixed-page readers.
ActionButtonData buildBookViewFitAction({
  required bool nextIsPage,
  required VoidCallback? onPressed,
  required bool compact,
  String Function(String)? translate,
}) {
  final visual = bookViewFitButtonVisual(
    nextIsPage: nextIsPage,
    translate: translate,
  );
  return ActionButtonData.simple(
    icon: visual.icon,
    tooltip: visual.tooltip,
    shortcut: visual.shortcut,
    onPressed: onPressed,
    compact: compact,
    actionId: ToolbarActionId.fitMode,
  );
}
