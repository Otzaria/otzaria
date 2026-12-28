import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/bookmarks/models/bookmark.dart';
import 'package:otzaria/bookmarks/utils/bookmark_from_tab.dart';
import 'package:otzaria/history/bloc/history_bloc.dart';
import 'package:otzaria/history/bloc/history_state.dart';
import 'package:otzaria/empty_library/library_setup_host.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/navigation/bloc/navigation_bloc.dart';
import 'package:otzaria/navigation/bloc/navigation_event.dart';
import 'package:otzaria/navigation/bloc/navigation_state.dart';
import 'package:otzaria/navigation/side_panels/side_panels_controller.dart';
import 'package:otzaria/navigation/title_bar_flyout/title_bar_flyout_controller.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_event.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/utils/ui/book_format_icon.dart';
import 'package:otzaria/utils/ui/reading_left_pane_policy.dart';
import 'package:otzaria/widgets/controls/action_buttons.dart';
import 'package:otzaria/widgets/layout/app_card.dart';
import 'package:otzaria/widgets/layout/centered_scrollable_state.dart';
import 'package:otzaria/widgets/text/app_section_label.dart';
import 'package:otzaria/workspaces/workspace_scope.dart';
import 'package:otzaria_icons/otzaria_icons.dart';

/// הספרים האחרונים לפי זהות הספר ולא לפי מספר המקומות ששמורים בהיסטוריה.
List<Bookmark> recentReadingBooks(Iterable<Bookmark> history, {int limit = 4}) {
  final result = <Bookmark>[];
  final seen = <String>{};
  if (limit <= 0) return result;
  for (final item in history) {
    if (item.isSearch || (item.book is! TextBook && item.book is! PdfBook)) {
      continue;
    }
    if (!seen.add(bookIdentity(item.book))) continue;
    result.add(item);
    if (result.length == limit) break;
  }
  return result;
}

/// מסך העיון כשאין כרטיסיות: הלוגו, הדרכים לפתוח ספר, והספרים האחרונים
/// מההיסטוריה השמורה (לא רק טאבים שנסגרו). בלי ספרייה — הגדרת הספרייה.
class RecentBooksEmptyState extends StatelessWidget {
  const RecentBooksEmptyState({super.key});

  static const double _logoSize = 148;
  static const double _shortWindowLogoSize = 80;
  static const double _maxWidth = 500;

  void _openBook(BuildContext context, Bookmark bookmark) {
    final tab = tabFromBookmark(
      bookmark,
      screenWidth: readingLayoutWidthOf(context),
    );
    context.read<TabsBloc>().add(
      OpenOrFocusTab(
        tab,
        targetTitle: bookmark.ref,
        matchHistorySlot: bookmark.targetKind == BookmarkTargetKind.book,
      ),
    );
    context.read<NavigationBloc>().add(const NavigateToScreen(Screen.reading));
  }

  List<Bookmark> _recentBooks(BuildContext context, HistoryState state) {
    if (state is! HistoryLoaded) return const [];
    final scope = WorkspaceScope.of(context, listen: true);
    return recentReadingBooks(
      state.history.where(
        (b) => scope.isVisible(b.workspaceId, legacyName: b.workspaceName),
      ),
      limit: WindowClass.isShortOf(context)
          ? 2
          : switch (WindowClass.of(context)) {
              WindowClass.compact => 2,
              WindowClass.medium => 3,
              WindowClass.expanded || WindowClass.large => 4,
            },
    );
  }

  @override
  Widget build(BuildContext context) {
    final isLibraryEmpty = context.select(
      (NavigationBloc bloc) => bloc.state.isLibraryEmpty,
    );
    if (isLibraryEmpty) return const LibrarySetupHost();
    final isShort = WindowClass.isShortOf(context);
    final theme = Theme.of(context);
    final panels = SidePanelsController.of(context);
    return BlocBuilder<HistoryBloc, HistoryState>(
      builder: (context, state) {
        final recent = _recentBooks(context, state);
        return CenteredScrollableState(
          padding: const EdgeInsets.all(AppTokens.spaceLG),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: _maxWidth),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ExcludeSemantics(
                  child: Image.asset(
                    'assets/icon/icon_256.png',
                    width: isShort ? _shortWindowLogoSize : _logoSize,
                    height: isShort ? _shortWindowLogoSize : _logoSize,
                    filterQuality: FilterQuality.medium,
                  ),
                ),
                const SizedBox(height: AppTokens.spaceSMD),
                Text(
                  'אוצריא',
                  style: theme.textTheme.displaySmall?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: AppTokens.spaceSM),
                Text(
                  'פותחים ספר מהספרייה או מהאיתור ומתחילים ללמוד',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodyLarge?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: AppTokens.spaceLG),
                Wrap(
                  alignment: WrapAlignment.center,
                  spacing: AppTokens.spaceSM,
                  runSpacing: AppTokens.spaceSM,
                  children: [
                    ActionButton.recommended(
                      text: 'דפדף בספרייה',
                      icon: FluentIcons.library_24_regular,
                      onPressed: () => panels.open(SidePanel.library),
                    ),
                    ActionButton.neutral(
                      text: 'איתור מקור',
                      icon: OtzariaIcons.book_search_24_regular,
                      onPressed: () => panels.open(SidePanel.findRef),
                    ),
                  ],
                ),
                if (recent.isNotEmpty) ...[
                  const SizedBox(height: AppTokens.spaceXL),
                  _buildRecent(context, recent),
                ],
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildRecent(BuildContext context, List<Bookmark> recent) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const AppSectionLabel('נפתחו לאחרונה'),
      const SizedBox(height: AppTokens.spaceSM),
      for (final bookmark in recent)
        Padding(
          padding: const EdgeInsets.only(bottom: AppTokens.spaceXS),
          child: AppCard(
            onTap: () => _openBook(context, bookmark),
            padding: const EdgeInsets.symmetric(
              horizontal: AppTokens.spaceSMD,
              vertical: AppTokens.spaceSM,
            ),
            child: Row(
              children: [
                Icon(bookFormatIcon(bookmark.book), size: AppTokens.iconMD),
                const SizedBox(width: AppTokens.spaceSM),
                Expanded(
                  child: Text(
                    bookmark.ref,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                ),
              ],
            ),
          ),
        ),
      Align(
        alignment: AlignmentDirectional.centerEnd,
        child: ActionButton.inline(
          text: 'היסטוריה מלאה',
          onPressed: () => TitleBarFlyoutController.of(
            context,
          ).open(TitleBarFlyout.history),
        ),
      ),
    ],
  );
}
