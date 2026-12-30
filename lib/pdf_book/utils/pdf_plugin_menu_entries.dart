import 'package:flutter/widgets.dart';
import 'package:otzaria/book_common/selection/selection_source_ranges.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/pdf_book/highlights/pdf_page_highlights.dart';
import 'package:otzaria/plugins/models/plugin_book_identity.dart';
import 'package:otzaria/plugins/models/plugin_context_menu_item.dart';
import 'package:otzaria/plugins/models/plugin_highlight.dart';
import 'package:otzaria/plugins/services/plugin_divine_names_filter.dart';
import 'package:otzaria/plugins/utils/highlight_click_resolver.dart';
import 'package:otzaria/plugins/utils/plugin_context_menu_entries.dart';
import 'package:otzaria/plugins/utils/plugin_filter_book_resolver.dart';
import 'package:otzaria/tabs/models/pdf_tab.dart';
import 'package:otzaria/utils/text/ref_helper.dart';
import 'package:otzaria/widgets/misc/app_popup_menu.dart';

/// The ref of [pageNumber] for plugins: its heading in the PDF outline, or
/// "עמוד N" when the outline has none.
String pdfPageRef(PdfBookTab tab, int pageNumber) {
  final ref = referenceFromPageNumber(
    pageNumber,
    tab.outline.value,
    tab.book.title,
  );
  return ref.isNotEmpty ? ref : 'עמוד $pageNumber';
}

/// What plugins receive for a right click on a PDF page. `sectionIndex` and
/// `currentIndex` are the 1-based page number, as in `reader.getCurrentState`.
/// A PDF has no marked names, so only the holy name follows the settings.
Map<String, dynamic> buildPdfPluginPayload({
  required Book book,
  required int pageNumber,
  required String? currentRef,
  String selectedText = '',
}) =>
    PluginDivineNamesPayload.text(
      PluginDivineNamesFilter.generalNames,
    ).attachTo({
      ...pluginMenuPayload(
        identity: PluginBookIdentity.toJsonWithUid(book),
        bookTitle: book.title,
        sectionIndex: pageNumber,
        currentRef: currentRef,
        text: selectedText,
      ),
      'pageNumber': pageNumber,
    });

/// The place fields of a PDF selection: one range per page.
Map<String, dynamic> pdfSelectionRangesPayload(
  Book book,
  List<SectionTextRange>? ranges,
  String? Function(int pageNumber) refOf,
) => pluginSelectionRangesPayload(
  ranges ?? const [],
  identity: {
    ...PluginBookIdentity.toJsonWithUid(book),
    'bookTitle': book.title,
  },
  refOf: refOf,
  pages: true,
);

/// What `reader.getSelection` gives for the selection in [tab], or null when
/// there is none or the document forbids copying.
Future<Map<String, dynamic>?> buildPdfCurrentSelection(
  PdfBookTab tab, {
  bool rawNames = false,
}) async {
  final viewer = tab.pdfViewerController;
  final highlights = PdfPageHighlights.of(viewer);
  final range = highlights?.selection;
  if (highlights == null ||
      range == null ||
      !viewer.textSelectionDelegate.isCopyAllowed) {
    return null;
  }
  final ranges = highlights.sourceRanges(range);
  final text = await viewer.textSelectionDelegate.getSelectedText();
  if (text.trim().isEmpty) return null;
  final page = range.start.text.pageNumber;
  return PluginDivineNamesPayload.select({
    ...buildPdfPluginPayload(
      book: tab.book,
      pageNumber: page,
      currentRef: pdfPageRef(tab, page),
      selectedText: text,
    ),
    ...pdfSelectionRangesPayload(
      tab.book,
      await ranges,
      (page) => pdfPageRef(tab, page),
    ),
  }, raw: rawNames);
}

/// Plugin entries for a right click on a PDF page. A selection whose pages
/// are not loaded yet ([loadedText] null) is read with [readSelectedText] on
/// click; a document that forbids copying gives the click without the text.
/// [sourceRanges] locates the selection in the text of its pages, and
/// [clicked] are the highlights under the click.
List<AppContextMenuEntry> buildPdfPluginMenuEntries({
  required Book book,
  required int pageNumber,
  required String? Function(int pageNumber) refOf,
  required bool hasSelection,
  required String? loadedText,
  required Future<String> Function() readSelectedText,
  required bool copyAllowed,
  required BuildContext menuContext,
  Future<List<SectionTextRange>?> Function()? sourceRanges,
  ({int page, List<PluginHighlight> highlights})? clicked,
  List<(String, PluginContextMenuItem)>? records,
  PluginSelectionActionDispatcher? selectionActionDispatcher,
}) => buildPluginContextMenuSection(
  context: hasSelection ? 'reader-pdf-selection' : 'reader-pdf',
  selection: buildPdfPluginPayload(
    book: book,
    pageNumber: pageNumber,
    currentRef: refOf(pageNumber),
    selectedText: copyAllowed ? loadedText ?? '' : '',
  ),
  menuContext: menuContext,
  book: pluginFilterBookOf(book),
  resolveSelection:
      hasSelection &&
          copyAllowed &&
          (loadedText == null || sourceRanges != null)
      ? () async {
          // נקרא לפני ההמתנה לטקסט: הבחירה עשויה להתאפס עם סגירת התפריט.
          final ranges = sourceRanges?.call();
          return {
            'text': loadedText ?? await readSelectedText(),
            ...pdfSelectionRangesPayload(book, await ranges, refOf),
          };
        }
      : null,
  additionalSection: hasSelection || clicked == null
      ? null
      : (
          context: 'reader-highlight',
          selection: {
            ...buildClickedHighlightsPayload(
              highlights: clicked.highlights,
              bookId: book.title,
              bookTitle: book.title,
              sectionIndex: clicked.page,
              currentRef: refOf(clicked.page),
              bookDbId: book.id,
              bookType: PluginBookIdentity.typeOf(book),
              bookSource: PluginBookIdentity.sourceOf(book),
              bookUid: PluginBookIdentity.uidOf(book),
            ),
            'pageNumber': clicked.page,
          },
        ),
  records: records,
  selectionActionDispatcher: selectionActionDispatcher,
);
