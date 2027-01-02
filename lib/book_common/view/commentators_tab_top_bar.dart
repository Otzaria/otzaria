import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:otzaria/theme/app_density.dart';
import 'package:otzaria/book_common/utils/reading_font_size.dart';
import 'package:otzaria/navigation/title_bar_flyout/title_bar_flyout_controller.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/shortcuts/shortcut_helper.dart';
import 'package:otzaria/shortcuts/shortcut_validator.dart';
import 'package:otzaria/widgets/controls/bar_button.dart';
import 'package:otzaria/widgets/misc/page_keys.dart';
import 'package:otzaria/widgets/navigation/app_top_bar.dart';
import 'package:otzaria/widgets/navigation/book_view_actions.dart';
import 'package:otzaria/widgets/navigation/nav_side_panel.dart';
import 'package:otzaria/widgets/navigation/reader_nav_center.dart';
import 'package:otzaria/widgets/navigation/responsive_action_bar.dart';
import 'package:otzaria_icons/otzaria_icons.dart';

/// קיצורי המקלדת של כרטיסיית מפרשים — אותן פעולות של כפתורי הסרגל.
/// Home/End גוללים את המפרשים לקצה, כי אין בכרטיסייה ספר שהם שייכים לו.
KeyEventResult handleCommentatorsTabShortcuts(
  BuildContext context,
  KeyEvent event, {
  required ValueChanged<double> onZoom,
  required VoidCallback onResetZoom,
  required VoidCallback onPrint,
  required VoidCallback onAddBookmark,
  required VoidCallback onSearch,
  required VoidCallback onToggleNavPane,
  required VoidCallback onPrevMajor,
  required VoidCallback onPrevMinor,
  required VoidCallback onNextMinor,
  required VoidCallback onNextMajor,
  required VoidCallback onToggleAllExpanded,
}) {
  if (ShortcutHelper.shouldIgnoreWhileEditing(event)) {
    return KeyEventResult.ignored;
  }
  for (final (key, action) in [
    (ShortcutValidator.printKey, onPrint),
    (ShortcutValidator.addBookmarkKey, onAddBookmark),
    (ShortcutValidator.currentWindowSearchKey, onSearch),
    ('key-shortcut-toggle-nav-pane', onToggleNavPane),
    if (!ShortcutHelper.isEditingText) ...[
      ('key-shortcut-prev-toc', onPrevMajor),
      ('key-shortcut-prev-segment', onPrevMinor),
      ('key-shortcut-next-segment', onNextMinor),
      ('key-shortcut-next-toc', onNextMajor),
      (ShortcutValidator.toggleAllCommentariesKey, onToggleAllExpanded),
      (
        ShortcutValidator.zoomInKey,
        () => onZoom(readingFontSizeStep),
      ),
      (
        ShortcutValidator.zoomOutKey,
        () => onZoom(-readingFontSizeStep),
      ),
      (ShortcutValidator.zoomResetKey, onResetZoom),
    ],
  ]) {
    if (ShortcutHelper.matchesShortcut(
      event,
      ShortcutValidator.getShortcutValue(key) ?? '',
    )) {
      action();
      return KeyEventResult.handled;
    }
  }
  return handlePageKeys(context, event);
}

/// קיצור "הרחב/כווץ את כל המפרשים" בחלונית מפרשים שבפוקוס (issue #6836).
/// null כשהאירוע אינו הקיצור, כדי שהטיפול הרגיל של החלונית ימשיך.
KeyEventResult? toggleAllCommentariesShortcut(
  KeyEvent event,
  VoidCallback onToggleAllExpanded,
) {
  final shortcut =
      ShortcutValidator.getShortcutValue(
        ShortcutValidator.toggleAllCommentariesKey,
      ) ??
      '';
  if (shortcut.isEmpty || !ShortcutHelper.matchesShortcut(event, shortcut)) {
    return null;
  }
  // matchesShortcut already filters ordinary typing while editing. For a
  // configured modified shortcut, also leave the editor in control, but only
  // after the key actually matched so unrelated panel keystrokes stay cheap.
  if (ShortcutHelper.isEditingText) {
    return null;
  }
  onToggleAllExpanded();
  return KeyEventResult.handled;
}

/// The top bar of a commentators tab, for text and PDF books: the side pane
/// toggles, the navigation between sections, and the tab's actions.
///
/// The four navigation arrows stay in the bar while they fit in the centre,
/// ahead of the title. Only when they do not fit do they move, all four, to
/// the icon row at the top of the "עוד" menu, as in the readers
/// ([ReaderNavCenter], [ReaderNavPlacement]).
///
/// The screens differ in how they navigate and in their text display
/// button, so those come from the screen, as do the tooltips that name the
/// larger navigation unit (a heading in PDF books, a chapter in text books).
class CommentatorsTabTopBar extends StatelessWidget {
  const CommentatorsTabTopBar({
    super.key,
    required this.title,
    required this.prevMajorTooltip,
    required this.nextMajorTooltip,
    required this.navPaneOpen,
    required this.navPeek,
    required this.onToggleNavPane,
    required this.onPrevMajor,
    required this.onPrevMinor,
    required this.onNextMinor,
    required this.onNextMajor,
    required this.textDisplayAction,
    required this.onPrint,
    required this.onZoom,
    required this.onSearch,
    required this.allExpanded,
    required this.onToggleAllExpanded,
    required this.onAddBookmark,
    required this.book,
    this.titleMaxLines,
  });

  final String title;
  final int? titleMaxLines;
  final String prevMajorTooltip;
  final String nextMajorTooltip;
  final bool navPaneOpen;
  final NavPanelPeekController navPeek;
  final VoidCallback onToggleNavPane;
  final VoidCallback onPrevMajor;
  final VoidCallback onPrevMinor;
  final VoidCallback onNextMinor;
  final VoidCallback onNextMajor;
  final ActionButtonData textDisplayAction;
  final VoidCallback onPrint;
  final ValueChanged<double> onZoom;
  final VoidCallback onSearch;
  final ValueListenable<bool> allExpanded;
  final VoidCallback onToggleAllExpanded;
  final VoidCallback onAddBookmark;

  /// The book whose bookmarks the bookmarks action lists.
  final Book book;

  static const _prevMinorTooltip = 'הקטע הקודם';
  static const _nextMinorTooltip = 'הקטע הבא';

  static String _expandAllTooltip(bool allExpanded) =>
      allExpanded ? 'כווץ את כל המפרשים' : 'הרחב את כל המפרשים';

  static IconData _expandAllIcon(bool allExpanded) => allExpanded
      ? FluentIcons.arrow_collapse_all_24_regular
      : FluentIcons.arrow_expand_all_24_regular;

  ActionButtonData _iconAction({
    required String tooltip,
    required IconData icon,
    required bool compact,
    required VoidCallback onPressed,
    ToolbarActionId? actionId,
  }) => ActionButtonData(
    widget: BarButton.icon(
      tooltip: tooltip,
      icon: icon,
      compact: compact,
      onPressed: onPressed,
    ),
    icon: icon,
    tooltip: tooltip,
    actionId: actionId,
    onPressed: onPressed,
  );

  @override
  Widget build(BuildContext context) {
    final compact = AppDensity.of(context).isCompact;
    void onZoomIn() => onZoom(readingFontSizeStep);
    void onZoomOut() => onZoom(-readingFontSizeStep);
    void onShowBookmarks() =>
        TitleBarFlyoutController.of(context).toggleBookBookmarks(book);
    // Per build: the centre writes it at layout, and this build's menu reads
    // it when it opens.
    final navPlacement = ReaderNavPlacement();
    return AppTopBar(
      minCenterWidth: ReaderNavCenter.minTitleWidth,
      leadingItems: [
        AppTopBarItem(
          widget: NavPanelToggleButton(
            isOpen: navPaneOpen,
            peek: navPeek,
            onToggle: onToggleNavPane,
          ),
        ),
      ],
      center: ReaderNavCenter(
        placement: navPlacement,
        title: AppTopBarTitle(
          child: Text(
            title,
            style: AppTopBar.titleStyle(context),
            textAlign: TextAlign.center,
            overflow: TextOverflow.ellipsis,
            maxLines: titleMaxLines,
          ),
        ),
        prevMajorTooltip: prevMajorTooltip,
        prevMinorTooltip: _prevMinorTooltip,
        nextMinorTooltip: _nextMinorTooltip,
        nextMajorTooltip: nextMajorTooltip,
        onPrevMajor: onPrevMajor,
        onPrevMinor: onPrevMinor,
        onNextMinor: onNextMinor,
        onNextMajor: onNextMajor,
      ),
      trailingItems: [
        AppTopBarItem(
          flexible: true,
          widget: ResponsiveActionBar(
            overflowMenuOffset: const Offset(0, 8),
            menuHeaderActions: buildBookViewNavigationActions(
              firstAction: buildBookViewPreviousTocNavigationAction(
                widget: const SizedBox.shrink(),
                tooltip: prevMajorTooltip,
                onPressed: onPrevMajor,
              ),
              previousAction: buildBookViewPreviousNavigationAction(
                widget: const SizedBox.shrink(),
                tooltip: _prevMinorTooltip,
                onPressed: onPrevMinor,
              ),
              nextAction: buildBookViewNextNavigationAction(
                widget: const SizedBox.shrink(),
                tooltip: _nextMinorTooltip,
                onPressed: onNextMinor,
              ),
              lastAction: buildBookViewNextTocNavigationAction(
                widget: const SizedBox.shrink(),
                tooltip: nextMajorTooltip,
                onPressed: onNextMajor,
              ),
            ),
            menuHeaderActionsVisible: () => !navPlacement.arrowsInBar,
            actions: [
              textDisplayAction,
              _iconAction(
                tooltip: 'הדפסה',
                icon: FluentIcons.print_24_regular,
                compact: compact,
                actionId: ToolbarActionId.print,
                onPressed: onPrint,
              ),
              _iconAction(
                tooltip: 'חיפוש',
                icon: OtzariaIcons.search_24_regular,
                compact: compact,
                actionId: ToolbarActionId.search,
                onPressed: onSearch,
              ),
              ActionButtonData(
                widget: ValueListenableBuilder<bool>(
                  valueListenable: allExpanded,
                  builder: (context, expanded, _) => BarButton.icon(
                    tooltip: _expandAllTooltip(expanded),
                    icon: _expandAllIcon(expanded),
                    compact: compact,
                    onPressed: onToggleAllExpanded,
                  ),
                ),
                icon: _expandAllIcon(allExpanded.value),
                tooltip: _expandAllTooltip(allExpanded.value),
                actionId: ToolbarActionId.expandAll,
                onPressed: onToggleAllExpanded,
              ),
              _iconAction(
                tooltip: 'הוסף סימניה',
                icon: FluentIcons.bookmark_add_24_regular,
                compact: compact,
                actionId: ToolbarActionId.bookmarkAdd,
                onPressed: onAddBookmark,
              ),
              _iconAction(
                tooltip: 'הגדל את גודל הטקסט',
                icon: FluentIcons.zoom_in_24_regular,
                compact: compact,
                actionId: ToolbarActionId.zoomIn,
                onPressed: onZoomIn,
              ),
              _iconAction(
                tooltip: 'הקטן את גודל הטקסט',
                icon: FluentIcons.zoom_out_24_regular,
                compact: compact,
                actionId: ToolbarActionId.zoomOut,
                onPressed: onZoomOut,
              ),
            ],
            alwaysInMenu: [
              _iconAction(
                tooltip: 'סימניות בספר זה',
                icon: FluentIcons.bookmark_multiple_24_regular,
                compact: compact,
                onPressed: onShowBookmarks,
              ),
            ],
          ),
        ),
      ],
    );
  }
}
