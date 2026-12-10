import 'package:flutter/material.dart';
import 'package:otzaria/history/bloc/history_bloc.dart';
import 'package:otzaria/navigation/bloc/navigation_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/models/tab.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/utils/text/text_highlight_range.dart';
import "package:flutter_bloc/flutter_bloc.dart";
import 'package:otzaria/utils/navigation/book_open_coordinator.dart';
import 'package:otzaria/utils/ui/reading_left_pane_policy.dart';

/// מתאם פתיחת הספרים של החלון ש-[context] שייך אליו.
BookOpenCoordinator bookOpenCoordinatorOf(
  BuildContext context, {
  bool fromLibrary = false,
}) => BookOpenCoordinator(
  tabsBloc: context.read<TabsBloc>(),
  historyBloc: context.read<HistoryBloc>(),
  navigationBloc: context.read<NavigationBloc>(),
  layoutWidth: readingLayoutWidthResolverOf(context),
  fromLibrary: fromLibrary,
);

/// מיקום חסר שומר על מקום הקריאה אם הספר כבר פתוח.
void openBook(
  BuildContext context,
  Book book,
  int? index,
  String searchQuery, {
  bool ignoreHistory = false,
  bool explicitIndex = false,
  int? fallbackIndex,
  bool requiresStableLayout = false,
  String? pinpointHighlight,
  bool markSection = false,
  String? markText,
  TextHighlightRange? markRange,
  bool selectLine = false,
  bool insertAdjacent = false,
  bool navigateToPositionIfReused = false,
  bool reuseOnlyAtSameLocation = false,
  List<String>? initialCommentators,
  String? markerReference,
}) {
  bookOpenCoordinatorOf(context).openBook(
    book,
    index,
    searchQuery,
    ignoreHistory: ignoreHistory,
    explicitIndex: explicitIndex,
    fallbackIndex: fallbackIndex,
    requiresStableLayout: requiresStableLayout,
    pinpointHighlight: pinpointHighlight,
    markSection: markSection,
    markText: markText,
    markRange: markRange,
    selectLine: selectLine,
    insertAdjacent: insertAdjacent,
    initialCommentators: initialCommentators,
    navigateToPositionIfReused: navigateToPositionIfReused,
    reuseOnlyAtSameLocation: reuseOnlyAtSameLocation,
    markerReference: markerReference,
  );
}

/// פותח טאב שכבר נבנה תוך שמירת היסטוריה, מיקוד וניווט למסך הקריאה.
void openPreparedTab(
  BuildContext context,
  OpenedTab tab, {
  bool insertAdjacent = false,
  bool navigateToPositionIfReused = false,
}) {
  bookOpenCoordinatorOf(context).openTab(
    tab,
    insertAdjacent: insertAdjacent,
    navigateToPositionIfReused: navigateToPositionIfReused,
  );
}
