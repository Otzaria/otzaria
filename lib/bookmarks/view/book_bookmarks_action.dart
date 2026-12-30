import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/material.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/navigation/title_bar_flyout/title_bar_flyout_controller.dart';
import 'package:otzaria/widgets/controls/bar_button.dart';
import 'package:otzaria/widgets/navigation/responsive_action_bar.dart';

/// The toolbar button that shows the bookmarks of [book]. [tourKey] marks it
/// for the reader tour.
ActionButtonData buildBookBookmarksAction(
  BuildContext context, {
  required Book book,
  required bool compact,
  Key? tourKey,
}) {
  const tooltip = 'סימניות בספר זה';
  final controller = TitleBarFlyoutController.of(context);
  return ActionButtonData(
    // אותה קבוצה כמו החלונית: לחיצה שנייה סוגרת אותה ולא פותחת מחדש.
    widget: TapRegion(
      groupId: controller,
      child: Builder(
        builder: (buttonContext) => BarButton.icon(
          key: tourKey,
          tooltip: tooltip,
          icon: FluentIcons.bookmark_multiple_24_regular,
          compact: compact,
          onPressed: () =>
              controller.toggleBookBookmarks(book, anchor: buttonContext),
        ),
      ),
    ),
    icon: FluentIcons.bookmark_multiple_24_regular,
    tooltip: tooltip,
    onPressed: () => controller.toggleBookBookmarks(book),
  );
}
