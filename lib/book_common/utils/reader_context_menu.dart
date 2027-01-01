import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/widgets.dart';
import 'package:otzaria/book_protection/models/book_protection.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/text_book/utils/reader_menu_entries.dart'
    show ReaderMenuSelection;
import 'package:otzaria/utils/text/text_highlight_range.dart';
import 'package:otzaria/widgets/misc/app_popup_menu.dart';
import 'package:otzaria/widgets/misc/direct_link_menu_entries.dart';
import 'package:otzaria_icons/otzaria_icons.dart';

/// התווית והאייקון של הפריט "קישורים" בתפריט ההקשר של טקסט ושל PDF.
const kReaderLinksMenuLabel = 'קישורים';
const kReaderLinksMenuIcon = OtzariaIcons.links_24_regular;

/// התווית של שורת הדיווח המאוחדת ([buildReportMenuEntry]).
const kReportMenuLabel = 'דווח על שגיאה';

/// תפריט ההקשר של קורא ספר, טקסט או PDF. מה ששונה בין סוגי הספרים מועבר
/// במפורש, ופריט אופציונלי שלא ניתן לו ערך אינו מוצג.
List<AppContextMenuEntry> buildReaderContextMenu({
  required AppContextMenuEntry actionsRow,
  AppContextMenuEntry? copyAsEntry,
  required String searchLabel,
  required IconData searchIcon,
  required VoidCallback onSearchInBook,
  required String commentatorsLabel,
  required bool commentatorsEnabled,
  List<AppContextMenuEntry>? commentatorChildren,
  List<AppContextMenuEntry> Function()? commentatorChildrenBuilder,
  Stream<Object?>? commentatorsRefreshStream,
  required AppContextMenuEntry linksEntry,
  List<AppContextMenuEntry> sourceEntries = const [],
  List<AppContextMenuEntry> dictionaryEntries = const [],
  required String bookmarkLabel,
  required VoidCallback onAddBookmark,
  VoidCallback? onReportError,
  VoidCallback? onReportMissingLink,
  ({bool enabled, VoidCallback onTap})? copyParagraph,
  List<AppContextMenuEntry> pluginEntries = const [],
}) {
  return [
    actionsRow,
    ?copyAsEntry,
    const AppContextMenuEntry.divider(),
    AppContextMenuEntry(
      label: searchLabel,
      icon: searchIcon,
      onTap: onSearchInBook,
    ),
    AppContextMenuEntry(
      label: commentatorsLabel,
      icon: OtzariaIcons.book_24_regular,
      enabled: commentatorsEnabled,
      children: commentatorChildren,
      childrenBuilder: commentatorChildrenBuilder,
      childrenRefreshStream: commentatorsRefreshStream,
    ),
    linksEntry,
    ...sourceEntries,
    ...dictionaryEntries,
    const AppContextMenuEntry.divider(),
    AppContextMenuEntry(
      label: bookmarkLabel,
      icon: FluentIcons.bookmark_add_24_regular,
      onTap: onAddBookmark,
    ),
    if (onReportMissingLink != null)
      ?buildReportMenuEntry(
        onReportBookError: onReportError,
        onReportMissingLink: onReportMissingLink,
      )
    else if (onReportError != null)
      AppContextMenuEntry(
        label: 'דווח על טעות בספר',
        icon: FluentIcons.error_circle_24_regular,
        onTap: onReportError,
      ),
    if (copyParagraph != null) ...[
      const AppContextMenuEntry.divider(),
      AppContextMenuEntry(
        label: 'העתק את כל הפסקה',
        icon: FluentIcons.document_copy_24_regular,
        enabled: copyParagraph.enabled,
        onTap: copyParagraph.onTap,
      ),
    ],
    ...pluginEntries,
  ];
}

/// שורת "דווח על שגיאה" אחת עם תת-תפריט — "על טעות בספר" ו"על יעד הקישור" — לכל
/// תפריט שיש בו קישור שאפשר לדווח על יעדו (#7384). פעולה שאינה זמינה מוצגת
/// מושבתת, כדי שמקום הפריטים לא ישתנה; null כששתיהן אינן זמינות.
///
/// [onReportMissingLink] ("קישור חסר כאן", #7372) מוצג רק כשניתן: בתפריט של
/// טקסט מסומן בספר, ושם אין קישור ולכן גם אין "על יעד הקישור".
AppContextMenuEntry? buildReportMenuEntry({
  VoidCallback? onReportBookError,
  VoidCallback? onReportLinkTarget,
  VoidCallback? onReportMissingLink,
}) {
  if (onReportBookError == null &&
      onReportLinkTarget == null &&
      onReportMissingLink == null) {
    return null;
  }
  return AppContextMenuEntry(
    label: kReportMenuLabel,
    icon: FluentIcons.error_circle_24_regular,
    children: [
      AppContextMenuEntry(
        label: 'על טעות בספר',
        icon: OtzariaIcons.book_24_regular,
        enabled: onReportBookError != null,
        onTap: onReportBookError,
      ),
      if (onReportMissingLink == null)
        AppContextMenuEntry(
          label: 'על יעד הקישור',
          icon: kReaderLinksMenuIcon,
          enabled: onReportLinkTarget != null,
          onTap: onReportLinkTarget,
        )
      else
        AppContextMenuEntry(
          label: 'קישור חסר כאן',
          icon: kReaderLinksMenuIcon,
          onTap: onReportMissingLink,
        ),
    ],
  );
}

/// שורת האייקונים בראש תפריט ההקשר של טקסט, מפרש ו-PDF. שיתוף וקישור מוצגים
/// רק כשניתנו; [searchEnabled] נקבע לפי הבחירה אם לא סופק.
AppContextMenuEntry buildReaderActionsRow({
  required ReaderMenuSelection selection,
  bool? searchEnabled,
  required VoidCallback onSearchAllBooks,
  required bool copyEnabled,
  required VoidCallback onCopy,
  VoidCallback? onShare,
  required VoidCallback onAddNote,
  String? noteTooltip,
  AppContextMenuIconAction? linkAction,
}) {
  return AppContextMenuEntry.iconRow([
    AppContextMenuIconAction(
      label: 'חיפוש',
      tooltip: selection.hasText
          ? 'חיפוש "${selection.quote(14)}" בכל הספרים'
          : 'חיפוש בכל הספרים',
      icon: FluentIcons.library_24_regular,
      enabled: searchEnabled ?? selection.hasText,
      onTap: onSearchAllBooks,
    ),
    AppContextMenuIconAction(
      label: 'העתקה',
      icon: FluentIcons.copy_24_regular,
      enabled: copyEnabled,
      onTap: onCopy,
    ),
    if (onShare != null)
      AppContextMenuIconAction(
        label: 'שיתוף',
        icon: OtzariaIcons.document_share_24_regular,
        enabled: copyEnabled,
        onTap: onShare,
      ),
    AppContextMenuIconAction(
      label: 'הערה',
      tooltip: noteTooltip,
      icon: FluentIcons.note_add_24_regular,
      onTap: onAddNote,
    ),
    ?linkAction,
  ]);
}

/// האייקון "קישור" בשורת האייקונים: העתקת קישור ישיר לשורה [index] בספר
/// [bookId].
AppContextMenuIconAction buildReaderDirectLinkAction({
  required int bookId,
  required BookSource source,
  required int index,
  required String? selectedText,
  TextMarkSelection? markSelection,
  required Future<BookProtection> Function() protection,
}) {
  return AppContextMenuIconAction(
    label: 'קישור',
    icon: OtzariaIcons.link_24_regular,
    submenuBuilder: () => buildDirectLinkSubmenuActions(
      bookId: bookId,
      source: source,
      index: index,
      selectedText: selectedText,
      markSelection: markSelection,
      protection: protection,
    ),
  );
}
