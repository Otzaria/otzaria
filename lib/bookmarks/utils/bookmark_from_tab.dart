import 'package:otzaria/bookmarks/models/bookmark.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/tabs/models/commentators_tab.dart';
import 'package:otzaria/tabs/models/pdf_commentators_tab.dart';
import 'package:otzaria/tabs/models/pdf_tab.dart';
import 'package:otzaria/tabs/models/reading_tab_history.dart';
import 'package:otzaria/tabs/models/tab.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/utils/text/ref_helper.dart';
import 'package:otzaria/utils/ui/reading_left_pane_policy.dart';
import 'package:pdfrx/pdfrx.dart';

/// כתובת השורה עם שם הספר: ה-heRef המלא (עד הפסוק) כשיש, אחרת נתיב הכותרות.
Future<String> _lineRef(
  TextBook book,
  int index,
  Future<List<TocEntry>> Function() tableOfContents,
) async {
  final heRef = await heRefFromDbLine(book, index);
  final isLineNumber =
      heRef != null &&
      book.source.isOfficial &&
      heRef == '${book.title} ${index + 1}';
  final ref =
      (isLineNumber ? null : heRef) ??
      await refFromDbLine(book, index) ??
      await refFromIndex(index, tableOfContents());
  final location = addBookTitleToRef(refUpToDaf(ref), book.title);
  return isLineNumber && location == book.title ? heRef : location;
}

/// בונה סימניה מטאב קריאה (טקסט/PDF/מפרשים) במיקומו הנוכחי.
///
/// מחזיר null לטאב שאינו ספר. [useStoredPositionFallback] — כשהטאב טרם נטען
/// (רקע), ליפול למיקום השמור בטאב במקום להחזיר null; ההיסטוריה משאירה false
/// כדי לא לרשום טאבים שלא נקראו בפועל.
Future<Bookmark?> bookmarkFromReadingTab(
  OpenedTab tab, {
  String? workspaceName,
  bool useStoredPositionFallback = false,
}) async {
  if (tab is CommentatorsTab) {
    final blocState = tab.blocState;
    if (blocState is TextBookLoaded && blocState.visibleIndices.isNotEmpty) {
      final index = tab.currentIndex;
      final selected = List.of(
        tab.selectedCommentators ?? blocState.activeCommentators,
      );
      final ref = await _lineRef(
        blocState.book,
        index,
        () => Future.value(blocState.tableOfContents),
      );
      return Bookmark(
        ref: 'מפרשים | $ref',
        book: blocState.book,
        index: index,
        commentatorsToShow: selected,
        workspaceName: workspaceName,
        targetKind: BookmarkTargetKind.commentators,
        bookSplitRecovery: tab.sourceTab.bookSplitRecovery,
      );
    }
    if (!useStoredPositionFallback) return null;
    final source = tab.sourceTab;
    final selected = List.of(
      tab.selectedCommentators ?? source.commentators ?? const <String>[],
    );
    final ref = await _lineRef(
      source.book,
      source.index,
      () => source.book.tableOfContents,
    );
    return Bookmark(
      ref: 'מפרשים | $ref',
      book: source.book,
      index: source.index,
      commentatorsToShow: selected,
      workspaceName: workspaceName,
      targetKind: BookmarkTargetKind.commentators,
      bookSplitRecovery: source.bookSplitRecovery,
    );
  }

  if (tab is TextBookTab) {
    final blocState = tab.blocState;
    final anchor = tab.lines.captureAnchor();
    final index = anchor?.line ?? tab.index;
    if (blocState is TextBookLoaded && blocState.visibleIndices.isNotEmpty) {
      final ref = await _lineRef(
        blocState.book,
        index,
        () => Future.value(blocState.tableOfContents),
      );
      return Bookmark(
        ref: ref,
        book: blocState.book,
        index: index,
        readingAnchor: anchor,
        bookSplitRecovery: tab.bookSplitRecovery,
        commentatorsToShow: blocState.activeCommentators,
        hasExplicitCommentators: blocState.hasExplicitCommentators,
        workspaceName: workspaceName,
      );
    }
    if (!useStoredPositionFallback) return null;
    final ref = await _lineRef(
      tab.book,
      index,
      () => tab.book.tableOfContents,
    );
    return Bookmark(
      ref: ref,
      book: tab.book,
      index: index,
      readingAnchor: anchor,
      bookSplitRecovery: tab.bookSplitRecovery,
      commentatorsToShow: tab.commentators ?? const [],
      hasExplicitCommentators: tab.commentators != null,
      workspaceName: workspaceName,
    );
  }

  if (tab is PdfBookTab) {
    if (!tab.pdfViewerController.isReady && !useStoredPositionFallback) {
      return null;
    }
    final page = tab.pdfViewerController.isReady
        ? (tab.pdfViewerController.pageNumber ?? tab.pageNumber)
        : tab.pageNumber;

    String ref;
    final outline = tab.outline.value;
    if (outline != null && outline.isNotEmpty) {
      final heading = findHeadingForPage(outline, page);
      ref = heading != null
          ? '${tab.title} $heading — עמוד $page'
          : '${tab.title} עמוד $page';
    } else {
      ref = '${tab.title} עמוד $page';
    }

    return Bookmark(
      ref: ref,
      book: tab.book,
      index: page,
      workspaceName: workspaceName,
    );
  }

  if (tab is PdfCommentatorsTab) {
    final sourceTab = tab.sourceTab;
    final page = sourceTab.pdfViewerController.isReady
        ? (sourceTab.pdfViewerController.pageNumber ?? sourceTab.pageNumber)
        : sourceTab.pageNumber;
    final heading = sourceTab.currentTitle.value.trim();
    final ref = heading.isNotEmpty
        ? 'מפרשים | ${sourceTab.book.title} $heading'
        : 'מפרשים | ${sourceTab.book.title} עמוד $page';

    return Bookmark(
      ref: ref,
      book: sourceTab.book,
      index: page,
      commentatorsToShow: sourceTab.activeCommentators.toList(),
      workspaceName: workspaceName,
      targetKind: BookmarkTargetKind.commentators,
      pdfCommentatorsHeading: heading.isEmpty ? null : heading,
    );
  }

  return null;
}

/// הטאב שפותח את [bookmark]. לסימניית מפרשים נבנה טאב מקור בלתי-תלוי
/// ונגזר ממנו PdfCommentatorsTab/CommentatorsTab; אחרת — טאב הספר עצמו.
/// [screenWidth] — רוחב החלון הפותח (ראה [readingLayoutWidthOf]).
OpenedTab tabFromBookmark(Bookmark bookmark, {double? screenWidth}) {
  bookmark = bookmark.forCurrentCatalog;
  final openLeftPane = shouldAutoOpenReadingLeftPane(screenWidth: screenWidth);
  if (bookmark.targetKind == BookmarkTargetKind.commentators) {
    if (bookmark.book is PdfBook) {
      final sourceTab = PdfBookTab(
        book: bookmark.book as PdfBook,
        pageNumber: bookmark.index,
        openLeftPane: openLeftPane,
      )..activeCommentators = bookmark.commentatorsToShow.toSet();
      sourceTab.currentTitle.value = bookmark.pdfCommentatorsHeading ?? '';
      return PdfCommentatorsTab(sourceTab: sourceTab);
    }

    final sourceTab = OpenedTab.fromBook(
      bookmark.book,
      bookmark.index,
      commentators: bookmark.commentatorsToShow,
      openLeftPane: openLeftPane,
      initialReadingAnchor: bookmark.readingAnchor,
      navigationHistory: bookmark.navigationHistory,
      bookSplitRecovery: bookmark.bookSplitRecovery,
    ) as TextBookTab;
    return CommentatorsTab(sourceTab: sourceTab)
      ..applyBookSelection = false
      ..selectedCommentators = List.of(bookmark.commentatorsToShow);
  }

  final tab = OpenedTab.fromBook(
    bookmark.book,
    bookmark.index,
    initialReadingAnchor: bookmark.readingAnchor,
    commentators:
        bookmark.commentatorsToShow.isEmpty && !bookmark.hasExplicitCommentators
        ? null
        : bookmark.commentatorsToShow,
    openLeftPane: openLeftPane,
    navigationHistory: bookmark.navigationHistory,
    bookSplitRecovery: bookmark.bookSplitRecovery,
  )..historySlot = bookmark.historySlot;
  restoreReadingTabNavigationHistory(tab, bookmark.navigationHistory);
  return tab;
}

/// מוצא את הכותרת המתאימה לעמוד מסוים ב-outline של PDF.
String? findHeadingForPage(List<PdfOutlineNode> outline, int page) {
  PdfOutlineNode? bestMatch;

  void searchNodes(List<PdfOutlineNode> nodes) {
    for (final node in nodes) {
      final nodePage = node.dest?.pageNumber;
      if (nodePage != null && nodePage <= page) {
        if (bestMatch == null ||
            nodePage > (bestMatch!.dest?.pageNumber ?? 0)) {
          bestMatch = node;
        }
        if (node.children.isNotEmpty) {
          searchNodes(node.children);
        }
      }
    }
  }

  searchNodes(outline);
  return bestMatch?.title;
}
