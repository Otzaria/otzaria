import 'package:otzaria/models/books.dart';
import 'package:otzaria/utils/text/copy_utils.dart';
import 'package:otzaria/utils/text/text_manipulation.dart' as utils;
import 'package:super_clipboard/super_clipboard.dart';

/// Builds the copied paragraph with its requested source headers.
/// Copy-only compatibility changes also apply to the headers.
Future<({String plainText, String htmlText})> buildParagraphCopyText({
  required String processedText,
  required int index,
  required String copyWithHeaders,
  required String copyHeaderFormat,
  TextBook? headerBook,
  List<String>? bookContent,
  bool Function(int)? isLineLoaded,
  bool convertQamatsQatan = false,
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
    convertQamatsQatan: convertQamatsQatan,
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
  bool plainTextOnly = false,
  bool convertQamatsQatan = false,
}) async {
  final text = await buildParagraphCopyText(
    processedText: processedText,
    index: index,
    copyWithHeaders: copyWithHeaders,
    copyHeaderFormat: copyHeaderFormat,
    headerBook: headerBook,
    bookContent: bookContent,
    isLineLoaded: isLineLoaded,
    convertQamatsQatan: convertQamatsQatan,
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
