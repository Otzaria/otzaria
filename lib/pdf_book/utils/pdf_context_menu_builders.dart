import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/foundation.dart' show VoidCallback, setEquals;
import 'package:otzaria/book_common/utils/reader_context_menu.dart';
import 'package:otzaria/models/link_types.dart';
import 'package:otzaria/models/links.dart' as otz_links;
import 'package:otzaria/text_book/utils/commentators_context_menu.dart';
import 'package:otzaria/text_book/utils/reader_menu_entries.dart';
import 'package:otzaria/utils/text/text_manipulation.dart' as utils;
import 'package:otzaria/widgets/misc/app_menu_exports.dart';

/// המפרשים והקישורים של שורות העמוד [startLine]–[endLine] (1-based) לתפריט ההקשר.
({List<String> commentators, List<otz_links.Link> links}) pdfPageMenuContent(
  List<otz_links.Link> pageLinks, {
  required int startLine,
  required int endLine,
}) {
  final commentators = {
    for (final link in pageLinks)
      if (LinkTypes.isDependentTextLink(link.connectionType))
        utils.getTitleFromPath(link.path2),
  };
  // בעמוד PDF אין סימון לשורת המקור, ולכן כתובת זהה מאוחדת בכל העמוד.
  return (
    commentators: commentators.toList()..sort(),
    links: paragraphReferenceLinks(
      linksByLine: const {},
      paragraphIndex: startLine - 1,
      queriedLinks: pageLinks,
    ),
  );
}

/// הפריט "קישורים" של עמוד PDF. תת־התפריט נבנה בעצלתיים, כדי שפתיחת התפריט
/// לא תמתין לפתרון ההפניות; בלי קישורים נשארים בו פריט החלונית והמפריד.
AppContextMenuEntry buildPdfLinksContextMenuEntry({
  required List<otz_links.Link> relevantLinks,
  required bool showOpenLinksPaneEntry,
  required VoidCallback onOpenLinksPane,
  required void Function(otz_links.Link link) onOpenLink,
}) {
  final openPaneEntry = showOpenLinksPaneEntry
      ? AppContextMenuEntry(
          label: 'פתח קישורים בחלונית צד',
          onTap: onOpenLinksPane,
        )
      : null;
  return AppContextMenuEntry(
    label: kReaderLinksMenuLabel,
    icon: kReaderLinksMenuIcon,
    enabled: relevantLinks.isNotEmpty,
    childrenBuilder: () => relevantLinks.isEmpty && openPaneEntry != null
        ? [openPaneEntry, const AppContextMenuEntry.divider()]
        : buildParagraphLinksMenuChildren(
            links: relevantLinks,
            isLoading: false,
            openPaneEntry: openPaneEntry,
            onOpenLink: onOpenLink,
          ),
  );
}

/// מעדכן ושומר בחירה שהשתנתה, ופותח את חלונית המפרשים בכל לחיצה.
void applyPdfCommentatorSelection({
  required Set<String> activeCommentators,
  required Set<String> updated,
  required VoidCallback onChanged,
  required VoidCallback onOpenPane,
}) {
  if (!setEquals(activeCommentators, updated)) {
    activeCommentators
      ..clear()
      ..addAll(updated);
    onChanged();
  }
  onOpenPane();
}

/// מחליף את תפריט ההקשר של pdfrx, כולל פעולות ברירת המחדל שלו כמו העתקה.
List<AppContextMenuEntry> buildPdfContextMenuEntries({
  required List<AppContextMenuEntry> Function() commentatorChildrenBuilder,
  required bool hasRelevantCommentators,
  required bool canSelectCommentators,
  required AppContextMenuEntry linksEntry,
  required bool hasTextSelection,
  required ReaderMenuSelection? selection,
  required bool canCopySelection,
  required VoidCallback onSearchInBook,
  required VoidCallback onSearchAllBooks,
  required VoidCallback onCopySelection,
  required VoidCallback onAddBookmark,
  required VoidCallback onAddNote,
  List<AppContextMenuEntry> markerEntries = const [],
}) {
  return buildReaderContextMenu(
    actionsRow: buildReaderActionsRow(
      selection: selection ?? ReaderMenuSelection(null),
      searchEnabled: hasTextSelection && (selection?.hasText ?? true),
      onSearchAllBooks: onSearchAllBooks,
      copyEnabled: canCopySelection,
      onCopy: onCopySelection,
      noteTooltip: 'הוסף הערה אישית',
      onAddNote: onAddNote,
    ),
    markerEntries: markerEntries,
    searchLabel: 'חיפוש בספר',
    searchIcon: FluentIcons.search_24_regular,
    onSearchInBook: onSearchInBook,
    commentatorsLabel: 'מפרשים',
    // התת-תפריט פעיל אם יש בדף מפרשים זמינים, או אם ניתן לפתוח את
    // חלונית בחירת המפרשים (כדי לאפשר בחירה התחלתית גם בדף ללא מפרשים).
    commentatorsEnabled: hasRelevantCommentators || canSelectCommentators,
    commentatorChildrenBuilder: commentatorChildrenBuilder,
    linksEntry: linksEntry,
    bookmarkLabel: 'הוסף סימניה לעמוד זה',
    onAddBookmark: onAddBookmark,
  );
}
