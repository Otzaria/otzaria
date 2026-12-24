import 'package:otzaria/book_common/utils/link_anchor_markers.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_display/models/text_display_profile.dart';
import 'package:otzaria/utils/text/copy_utils.dart';
import 'package:otzaria/utils/text/text_manipulation.dart' as utils;
import 'package:super_clipboard/super_clipboard.dart';

final _anchorMarkerSpan = RegExp(
  r'(<span class="link-anchor [^>]*>)([^<]*)(</span>)',
);
final _space = RegExp(r'\s');
final _spaceAfterAnchor = RegExp(
  r'(?:<[^>]+>)*(?:\s|<br(?:\s[^>]*)?/?>)',
  caseSensitive: false,
);

/// Paragraph [index] ([text]) with the commentators' anchor markers, as the
/// reader shows them, when both the body and [copyProfile] show them — so
/// "copy the whole paragraph" copies what Ctrl+C copies (#7960). The space
/// the display puts around a marker (thin or regular) is copied as a regular
/// space, so the letter does not stick to the next word.
String withLinkAnchorMarkersForCopy({
  required String text,
  required int index,
  required TextBookLoaded state,
  required TextDisplayProfile? copyProfile,
  required Map<String, int> styleIndexByCommentator,
}) {
  if (copyProfile?.showAnchorMarkers != true ||
      !state.bodyDisplayProfile.showAnchorMarkers ||
      // An alternate edition: the anchors point into the main edition.
      state.book.versionTitle != null) {
    return text;
  }
  final anchorLinks = state.bodyAnchorLinksAt(index);
  if (anchorLinks.isEmpty) return text;
  final marked = injectLinkAnchorMarkers(
    rawLine: text,
    sourceRawLine: text,
    anchorLinks: anchorLinks,
    styleIndexByCommentator: styleIndexByCommentator,
    notes: state.bookNotes.notesAt(index),
    baseTitle: state.book.title,
  );
  return withCopiedAnchorMarkerSpaces(marked);
}

/// מנרמל רווחים בתוך ציוני המפרשים ב-[html] כדי שהציון יישאר מופרד מהמילה.
String withCopiedAnchorMarkerSpaces(String html) =>
    html.replaceAllMapped(_anchorMarkerSpan, (m) {
      var marker = m[2]!.replaceAll(_space, ' ');
      if (marker.endsWith(' ') &&
          _spaceAfterAnchor.matchAsPrefix(m.input, m.end) != null) {
        marker = marker.trimRight();
      }
      return '${m[1]}$marker${m[3]}';
    });

/// The plain and HTML text that copying paragraph [index] puts on the
/// clipboard: [processedText], the paragraph as the copy profile renders it,
/// with the headers that [copyWithHeaders] asks for. The headers name
/// [headerBook] and its path in [bookContent] and [tableOfContents] (the
/// reader's own; null reads it from the library); without a book there are
/// no headers.
Future<({String plainText, String htmlText})> buildParagraphCopyText({
  required String processedText,
  required int index,
  required String copyWithHeaders,
  required String copyHeaderFormat,
  TextBook? headerBook,
  List<String>? bookContent,
  bool Function(int)? isLineLoaded,
  List<TocEntry>? tableOfContents,
}) async {
  final plainText = utils.stripHtmlIfNeeded(processedText);
  var finalText = plainText;
  var finalHtmlText = processedText;

  if (copyWithHeaders != 'none' && headerBook != null) {
    final bookName = CopyUtils.extractBookName(headerBook);
    final currentPath = await CopyUtils.extractCurrentPath(
      headerBook,
      index,
      bookContent: bookContent,
      isLineLoaded: isLineLoaded,
      tableOfContents: tableOfContents,
    );
    finalText = CopyUtils.formatTextWithHeaders(
      originalText: plainText,
      copyWithHeaders: copyWithHeaders,
      copyHeaderFormat: copyHeaderFormat,
      bookName: bookName,
      currentPath: currentPath,
    );
    finalHtmlText = CopyUtils.formatTextWithHeaders(
      originalText: processedText,
      copyWithHeaders: copyWithHeaders,
      copyHeaderFormat: copyHeaderFormat,
      bookName: bookName,
      currentPath: currentPath,
    );
  }

  // The holy name was already replaced by the copy profile.
  final copyContent = CopyUtils.applyCopyPreferencesForClipboard(
    plainText: finalText,
    htmlText: finalHtmlText,
    replaceHolyNames: false,
  );
  return (plainText: copyContent.plainText, htmlText: copyContent.htmlText);
}

/// Copies paragraph [index] to the clipboard, as built by
/// [buildParagraphCopyText].
Future<void> copyParagraphToClipboard({
  required String processedText,
  required int index,
  required String copyWithHeaders,
  required String copyHeaderFormat,
  required String fontFamily,
  required double fontSize,
  TextBook? headerBook,
  List<String>? bookContent,
  bool Function(int)? isLineLoaded,
  List<TocEntry>? tableOfContents,
  bool plainTextOnly = false,
}) async {
  final text = await buildParagraphCopyText(
    processedText: processedText,
    index: index,
    copyWithHeaders: copyWithHeaders,
    copyHeaderFormat: copyHeaderFormat,
    headerBook: headerBook,
    bookContent: bookContent,
    isLineLoaded: isLineLoaded,
    tableOfContents: tableOfContents,
  );
  await SystemClipboard.instance?.write([
    CopyUtils.buildClipboardItem(
      plainText: text.plainText,
      htmlText: text.htmlText,
      fontFamily: fontFamily,
      fontSize: fontSize,
      plainTextOnly: plainTextOnly,
    ),
  ]);
}
