import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/widgets.dart';
import 'package:html/dom.dart' as html_dom;
import 'package:html/parser.dart' as html_parser;
import 'package:otzaria/book_protection/models/book_protection.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/text_book/utils/inline_notes_utils.dart' as notes;
import 'package:otzaria/tools/dictionary/dictionary_context_menu_entries.dart';
import 'package:otzaria/tools/dictionary/repository/dictionary_lookup_repository.dart';
import 'package:otzaria/utils/text/word_at_position.dart';
import 'package:otzaria/utils/text/global_search_helper.dart';
import 'package:otzaria/utils/text/text_highlight_range.dart';
import 'package:otzaria/utils/text/text_manipulation.dart' as utils;
import 'package:otzaria/widgets/misc/app_popup_menu.dart';
import 'package:otzaria/widgets/misc/direct_link_menu_entries.dart';
import 'package:otzaria/widgets/misc/link_context_menu_entry.dart';
import 'package:otzaria_icons/otzaria_icons.dart';

/// בחירת טקסט לחיפוש: ללא ניקוד וטעמים, ועם רווחים ומעברי שורה מכווצים.
class ReaderMenuSelection {
  ReaderMenuSelection(
    String? selectedText, {
    List<String>? sourceLines,
    int? lineStart,
    int? lineEnd,
  }) : hasOriginalText = _clean(selectedText).isNotEmpty,
       cleaned = _clean(
         _withoutFootnoteMarkers(selectedText, sourceLines, lineStart, lineEnd),
       );

  final String cleaned;
  final bool hasOriginalText;

  bool get hasText => cleaned.isNotEmpty;

  /// [cleaned] cut to [maxChars] graphemes, for labels and tooltips.
  String quote(int maxChars) {
    final prefix = cleaned.characters.take(maxChars + 1);
    return prefix.length > maxChars ? '${prefix.take(maxChars)}...' : cleaned;
  }

  static String? _withoutFootnoteMarkers(
    String? text,
    List<String>? lines,
    int? start,
    int? end,
  ) {
    if (text == null ||
        text.isEmpty ||
        lines == null ||
        start == null ||
        end == null ||
        start < 0 ||
        end < start ||
        end >= lines.length) {
      return text;
    }
    final source = lines.getRange(start, end + 1).join('\n');
    if (!source.contains('footnote-marker')) return text;
    final selected = _clean(utils.removeSearchInvisibles(text));
    if (selected.isEmpty) return text;
    final selectedKey = _matchingKey(selected);
    final withoutBodies = notes.stripInlineNotes(source);
    final withoutPunctuation = utils.removePunctuation(withoutBodies);
    String? result;
    for (final html in {
      withoutBodies,
      withoutPunctuation,
    }) {
      final mapped = _mapFootnoteMarkers(html);
      final sourceKey = _matchingKey(mapped.text);
      var start = sourceKey.indexOf(selectedKey);
      var occurrences = 0;
      while (start >= 0) {
        if (++occurrences > 12) return text;
        final query = StringBuffer();
        var removed = false;
        for (var i = 0; i < selected.length; i++) {
          if (mapped.markers[start + i]) {
            query.write(' ');
            removed = true;
          } else {
            query.write(selected[i]);
          }
        }
        if (!removed) return text;
        final candidate = _clean(query.toString());
        if (result != null && result != candidate) return text;
        result = candidate;
        start = sourceKey.indexOf(selectedKey, start + 1);
      }
    }
    return result ?? text;
  }

  static ({String text, List<bool> markers}) _mapFootnoteMarkers(String html) {
    final fragment = html_parser.parseFragment(html);
    final hasNikud = utils.hasNikud(fragment.text ?? '');
    final text = StringBuffer();
    final markers = <bool>[];
    var pendingSpace = false;
    void append(String value, bool insideMarker) {
      if (hasNikud) value = utils.removeVolwels(value);
      final normalized = utils
          .removeSearchInvisibles(value)
          .replaceAll(RegExp(r'\s+'), ' ');
      for (var i = 0; i < normalized.length; i++) {
        final character = normalized[i];
        if (character == ' ') {
          pendingSpace = true;
        } else {
          if (pendingSpace && text.isNotEmpty) {
            text.write(' ');
            markers.add(false);
          }
          pendingSpace = false;
          text.write(character);
          markers.add(insideMarker);
        }
      }
    }

    final breakingTags = <String, bool>{};
    void visit(html_dom.Node node, bool insideMarker) {
      if (node is html_dom.Text) {
        append(node.data, insideMarker);
      } else if (node is html_dom.Element) {
        final tag = node.localName ?? '';
        final marker =
            insideMarker ||
            (tag == 'sup' && node.classes.contains('footnote-marker'));
        final breaks = breakingTags.putIfAbsent(
          tag,
          () => utils.stripHtmlIfNeeded('<$tag>') == ' ',
        );
        if (breaks) append(' ', marker);
        for (final child in node.nodes) {
          visit(child, marker);
        }
        if (breaks) append(' ', marker);
      }
    }

    // גבולות הסמן נקבעים לפני הסרת התגים, כך שפיסוק סמוך נשאר בגוף הטקסט.
    for (final node in fragment.nodes) {
      visit(node, false);
    }
    return (text: text.toString(), markers: markers);
  }

  static String _matchingKey(String text) {
    final replaced = utils.replaceHolyNames(text);
    return replaced.length == text.length ? replaced : text;
  }

  static String _clean(String? text) {
    var raw = text?.trim() ?? '';
    if (utils.hasNikud(raw)) raw = utils.removeVolwels(raw);
    return raw.trim().replaceAll(RegExp(r'\s+'), ' ');
  }
}

/// שורת פעולות לטקסט הראשי: חיפוש, העתקה, שיתוף (כש-[onShare] ניתן: מובייל),
/// הערה וקישור.
/// [selectedText] מועתק כפי שהוצג; [sourceSelectedText] משמש להדגשה במקור.
AppContextMenuEntry buildReaderIconRow({
  required BuildContext context,
  required ReaderMenuSelection selection,
  required Book book,
  required int paragraphIndex,
  required String? selectedText,
  required String? sourceSelectedText,
  TextMarkSelection? markSelection,
  required VoidCallback onCopy,
  required VoidCallback onAddNote,
  BookProtection protection = BookProtection.none,
  VoidCallback? onShare,
}) {
  final bookId = book.id;
  return buildReaderActionsRow(
    selection: selection,
    onSearch: () =>
        openGlobalSearch(context, selection.cleaned, insertAdjacent: true),
    copyEnabled: selectedText?.trim().isNotEmpty == true,
    onCopy: onCopy,
    onShare: onShare,
    onAddNote: onAddNote,
    linkAction: bookId == null
        ? null
        : buildReaderDirectLinkAction(
            bookId: bookId,
            source: book.source,
            index: paragraphIndex,
            selectedText: sourceSelectedText,
            markSelection: markSelection,
            protection: () async => protection,
          ),
  );
}

/// שורת האייקונים שבראש תפריט ההקשר של כל קורא — טקסט, מפרש ו-PDF: חיפוש
/// בכל הספרים, העתקה, שיתוף (כש-[onShare] ניתן), הערה, וקישור ישיר (כש-
/// [linkAction] ניתן). [searchEnabled] נקבע לפי הבחירה אם לא סופק.
AppContextMenuEntry buildReaderActionsRow({
  required ReaderMenuSelection selection,
  bool? searchEnabled,
  required VoidCallback onSearch,
  required bool copyEnabled,
  required VoidCallback onCopy,
  VoidCallback? onShare,
  required VoidCallback onAddNote,
  String? noteTooltip,
  AppContextMenuIconAction? linkAction,
}) {
  return AppContextMenuEntry.iconRow([
    buildSearchAllBooksIconAction(
      selection: selection,
      enabled: searchEnabled,
      onTap: onSearch,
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

/// פעולת "קישור" בשורת האייקונים: העתקת קישור ישיר לשורה [index] בספר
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

/// תפריט ההקשר של קורא ספר — טקסט או PDF — ממקור אחד: שורת האייקונים,
/// חיפוש בספר, מפרשים, קישורים, סימניה ודיווח, העתקת הפסקה ופריטי התוספים.
/// מה ששונה בין סוגי הספרים מועבר במפורש; פריט שלא ניתן לו ערך לא מוצג.
/// [commentatorChildren] מוכנים מראש (PDF), ו-[commentatorChildrenBuilder]
/// נבנים בפתיחת תת־התפריט ומתרעננים מ-[childrenRefreshStream] (טקסט).
List<AppContextMenuEntry> buildReaderContextMenu({
  required AppContextMenuEntry actionsRow,
  AppContextMenuEntry? copyAsEntry,
  required String searchLabel,
  required IconData searchIcon,
  required VoidCallback onSearch,
  required String commentatorsLabel,
  required bool commentatorsEnabled,
  List<AppContextMenuEntry>? commentatorChildren,
  List<AppContextMenuEntry> Function()? commentatorChildrenBuilder,
  Stream<Object?>? childrenRefreshStream,
  required AppContextMenuEntry linksEntry,
  List<AppContextMenuEntry> sourceEntries = const [],
  List<AppContextMenuEntry> dictionaryEntries = const [],
  required String bookmarkLabel,
  required VoidCallback onAddBookmark,
  VoidCallback? onReportError,
  ({bool enabled, VoidCallback onTap})? copyParagraph,
  List<AppContextMenuEntry> pluginEntries = const [],
}) {
  return [
    actionsRow,
    ?copyAsEntry,
    const AppContextMenuEntry.divider(),
    AppContextMenuEntry(label: searchLabel, icon: searchIcon, onTap: onSearch),
    AppContextMenuEntry(
      label: commentatorsLabel,
      icon: OtzariaIcons.book_24_regular,
      enabled: commentatorsEnabled,
      children: commentatorChildren,
      childrenBuilder: commentatorChildrenBuilder,
      childrenRefreshStream: childrenRefreshStream,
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
    if (onReportError != null)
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

/// הפריט "קישורים" של תפריט ההקשר, בטקסט וב-PDF. תת־התפריט נבנה בעצלתיים,
/// כדי שפתיחת התפריט הראשי לא תמתין לפתרון ההפניות של הקישורים.
AppContextMenuEntry buildReaderLinksMenuEntry({
  required bool enabled,
  required List<AppContextMenuEntry> Function() childrenBuilder,
  Stream<Object?>? childrenRefreshStream,
  VoidCallback? onEmptySubmenuTap,
  bool Function()? emptySubmenuActionEnabled,
}) {
  return AppContextMenuEntry(
    label: 'קישורים',
    icon: OtzariaIcons.links_24_regular,
    enabled: enabled,
    childrenBuilder: childrenBuilder,
    childrenRefreshStream: childrenRefreshStream,
    onEmptySubmenuTap: onEmptySubmenuTap,
    emptySubmenuActionEnabled: emptySubmenuActionEnabled,
  );
}

/// תווית "חיפוש בספר" של קורא טקסט: מצטטת את הבחירה כשיש כזו.
String readerSearchInBookLabel(ReaderMenuSelection selection) =>
    selection.hasText ? 'חפש "${selection.quote(10)}" בספר זה' : 'חיפוש';

/// פעולת חיפוש בכל הספרים; [enabled] נקבע לפי הבחירה אם לא סופק.
AppContextMenuIconAction buildSearchAllBooksIconAction({
  required ReaderMenuSelection selection,
  required VoidCallback onTap,
  bool? enabled,
}) {
  return AppContextMenuIconAction(
    label: 'חיפוש',
    tooltip: selection.hasText
        ? 'חיפוש "${selection.quote(14)}" בכל הספרים'
        : 'חיפוש בכל הספרים',
    icon: FluentIcons.library_24_regular,
    enabled: enabled ?? selection.hasText,
    onTap: onTap,
  );
}

/// The links listed in a paragraph's "קישורים" submenu: [links] without the
/// one already shown by the direct source item.
List<Link> paragraphLinksMenuVisibleLinks(
  List<Link> links,
  Link? displayedSourceLink,
) {
  final sourceIdentity = displayedSourceLink?.contentIdentityKey;
  if (sourceIdentity == null) return links;
  return links
      .where((link) => _isParagraphLinkMenuVisible(link, sourceIdentity))
      .toList();
}

bool _isParagraphLinkMenuVisible(Link link, String? sourceIdentity) =>
    sourceIdentity == null || link.contentIdentityKey != sourceIdentity;

/// Whether the "קישורים" row has anything to open: a link beyond the source
/// item, or links still loading. Otherwise the row is shown disabled.
bool hasParagraphLinksMenuItems({
  required List<Link> links,
  required bool isLoading,
  Link? displayedSourceLink,
}) {
  if (isLoading) return true;
  final sourceIdentity = displayedSourceLink?.contentIdentityKey;
  return links.any(
    (link) => _isParagraphLinkMenuVisible(link, sourceIdentity),
  );
}

/// Whether the links row should open the sidebar directly when its only link
/// is already available as the direct source entry.
bool shouldOpenLinksPaneDirectly({
  required List<Link> links,
  required bool isLoading,
  required bool canOpenLinksPane,
  required Link? displayedSourceLink,
}) {
  if (isLoading ||
      !canOpenLinksPane ||
      links.isEmpty ||
      displayedSourceLink == null) {
    return false;
  }
  return paragraphLinksMenuVisibleLinks(links, displayedSourceLink).isEmpty;
}

/// The children of a paragraph's "קישורים" submenu: [openPaneEntry], when
/// given, then one entry per link. While the links of the paragraph are
/// still loading and none is known yet, a disabled "loading" entry.
/// [displayedSourceLink] is already reachable through the direct source item;
/// only that exact target, range and library are omitted from this submenu.
List<AppContextMenuEntry> buildParagraphLinksMenuChildren({
  required List<Link> links,
  required bool isLoading,
  required bool? removeNikud,
  required bool? removePunctuation,
  required double? maxFontSize,
  required void Function(Link link) onOpenLink,
  AppContextMenuEntry? openPaneEntry,
  Link? displayedSourceLink,
}) {
  final visibleLinks = paragraphLinksMenuVisibleLinks(
    links,
    displayedSourceLink,
  );
  if (visibleLinks.isEmpty) {
    return isLoading
        ? const [AppContextMenuEntry(label: 'טוען קישורים…', enabled: false)]
        : const <AppContextMenuEntry>[];
  }
  return [
    if (openPaneEntry != null) ...[
      openPaneEntry,
      const AppContextMenuEntry.divider(),
    ],
    for (final link in visibleLinks)
      buildLinkContextMenuEntry(
        link: link,
        removeNikud: removeNikud,
        removePunctuation: removePunctuation,
        maxFontSize: maxFontSize,
        onTap: () => onOpenLink(link),
      ),
  ];
}

/// The dictionary section of a reader's context menu, after a divider: the
/// lookups for [selectedText], or for the word under [tapPosition] when
/// nothing is selected. Empty when there is nothing to look up.
List<AppContextMenuEntry> buildReaderDictionaryEntries({
  required BuildContext context,
  required String? selectedText,
  required Offset tapPosition,
  required DictionaryLookupRepository repository,
}) {
  final lookupText = (selectedText?.trim().isNotEmpty == true)
      ? selectedText
      : wordAtGlobalPosition(
          tapPosition,
          view: context.findAncestorWidgetOfExactType<View>()?.view,
        );
  final entries = buildDictionaryContextMenuEntries(
    context: context,
    selectedText: lookupText,
    repository: repository,
  );
  if (entries.isEmpty) return const [];
  return [const AppContextMenuEntry.divider(), ...entries];
}

/// The entry of a reader's "קישורים" submenu that opens the links pane.
AppContextMenuEntry buildOpenLinksPaneEntry({required VoidCallback onTap}) =>
    AppContextMenuEntry(
      label: 'פתח קישורים בחלונית צד',
      icon: FluentIcons.panel_right_24_regular,
      onTap: onTap,
    );
