import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/widgets.dart';
import 'package:html/dom.dart' as html_dom;
import 'package:html/parser.dart' as html_parser;
import 'package:otzaria/book_common/utils/reader_context_menu.dart';
import 'package:otzaria/book_protection/models/book_protection.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/link_types.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/text_book/utils/inline_notes_utils.dart' as notes;
import 'package:otzaria/tools/dictionary/dictionary_context_menu_entries.dart';
import 'package:otzaria/tools/dictionary/repository/dictionary_lookup_repository.dart';
import 'package:otzaria/utils/text/word_at_position.dart';
import 'package:otzaria/utils/text/global_search_helper.dart';
import 'package:otzaria/utils/text/text_highlight_range.dart';
import 'package:otzaria/utils/text/text_manipulation.dart' as utils;
import 'package:otzaria/widgets/misc/app_popup_menu.dart';
import 'package:otzaria/widgets/misc/link_context_menu_entry.dart';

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

/// שורת האייקונים של הטקסט הראשי; שיתוף מוצג כש-[onShare] ניתן (מובייל).
/// [selectedText] מועתק כפי שהוצג; [sourceSelectedText] משמש להדגשה במקור.
AppContextMenuEntry buildTextBookActionsRow({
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
    onSearchAllBooks: () =>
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

/// תווית "חיפוש בספר" של קורא טקסט: מצטטת את הבחירה כשיש כזו.
String readerSearchInBookLabel(ReaderMenuSelection selection) =>
    selection.hasText ? 'חפש "${selection.quote(10)}" בספר זה' : 'חיפוש';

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

/// קישורי הפסקה בקבוצות של מקורות, הפניות מעוגנות ושאר הקישורים.
/// סדר הקישורים בתוך כל קבוצה נשמר.
@visibleForTesting
List<List<Link>> groupParagraphLinks(List<Link> links) {
  final groups = <List<Link>>[[], [], []];
  for (final link in links) {
    groups[_paragraphLinkGroup(link)].add(link);
  }
  return groups;
}

int _paragraphLinkGroup(Link link) {
  final type = LinkTypes.normalize(link.connectionType);
  // הצהרות הבסיס חלקיות, ולכן SOURCE מחוץ למשפחה נשאר בשאר הקישורים.
  if (type == LinkTypes.source) return link.declaredBase == false ? 2 : 0;
  // עוגן בצד המקושר לבדו אינו מוכיח שהפסקה הנוכחית מצטטת את היעד.
  final citesHere =
      type == LinkTypes.linker &&
      (link.anchorStart != null || link.anchorSpans.isNotEmpty);
  return citesHere ? 1 : 2;
}

/// The children of a paragraph's "קישורים" submenu: [openPaneEntry], when
/// given, then the links in [groupParagraphLinks] order, with a divider
/// between non-empty groups. While the links of the paragraph are
/// still loading and none is known yet, a disabled "loading" entry.
/// [displayedSourceLink] is already reachable through the direct source item;
/// only that exact target, range and library are omitted from this submenu.
/// [reportActionForLink] gives each link's "report the link target" action
/// in its hover preview (#8494); null for a link that cannot be reported.
List<AppContextMenuEntry> buildParagraphLinksMenuChildren({
  required List<Link> links,
  required bool isLoading,
  bool? removeNikud,
  bool? removePunctuation,
  double? maxFontSize,
  required void Function(Link link) onOpenLink,
  AppContextMenuEntry? openPaneEntry,
  Link? displayedSourceLink,
  VoidCallback? Function(Link link)? reportActionForLink,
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
  final groups = groupParagraphLinks(
    visibleLinks,
  ).where((group) => group.isNotEmpty).toList();
  return [
    if (openPaneEntry != null) ...[
      openPaneEntry,
      const AppContextMenuEntry.divider(),
    ],
    for (var i = 0; i < groups.length; i++) ...[
      if (i > 0) const AppContextMenuEntry.divider(),
      for (final link in groups[i])
        buildLinkContextMenuEntry(
          link: link,
          removeNikud: removeNikud,
          removePunctuation: removePunctuation,
          maxFontSize: maxFontSize,
          onTap: () => onOpenLink(link),
          onReportTarget: reportActionForLink?.call(link),
        ),
    ],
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
