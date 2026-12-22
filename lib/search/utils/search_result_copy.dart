import 'package:flutter/services.dart';
import 'package:otzaria/search/models/search_engine_types.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/search/utils/snippet_builder.dart';
import 'package:otzaria/settings/settings_exports.dart';
import 'package:otzaria/utils/text/copy_utils.dart';
import 'package:otzaria/utils/text/text_manipulation.dart' as utils;

/// מעתיק את טקסט התוצאה, כמו העתקה ממסך הקריאה: המקור והכותרת מצורפים לפי
/// ההגדרות. [titleText] כבר עבר החלפת שמות קודש.
Future<bool> copySearchResultText({
  required SearchResult result,
  required String rawHtml,
  required String titleText,
  required SettingsState settingsState,
}) {
  final textToCopy = formatSearchResultText(
    result: result,
    rawHtml: rawHtml,
    titleText: titleText,
    settingsState: settingsState,
  );
  return CopyUtils.copyPlainTextToClipboard(textToCopy);
}

String formatSearchResultText({
  required SearchResult result,
  required String rawHtml,
  required String titleText,
  required SettingsState settingsState,
  bool includeSource = false,
}) {
  final plainText =
      SnippetBuilder.annotatedPlainText(rawHtml) ??
      utils.stripHtmlPreservingBreaks(rawHtml);
  final bookName = settingsState.replaceHolyNames
      ? utils.replaceHolyNames(result.title, style: settingsState.holyNameStyle)
      : result.title;
  return CopyUtils.formatTextWithHeaders(
    originalText: plainText,
    copyWithHeaders: includeSource
        ? 'book_and_path'
        : settingsState.copyWithHeaders,
    copyHeaderFormat: settingsState.copyHeaderFormat,
    bookName: bookName,
    currentPath: CopyUtils.referencePath(
      bookName: bookName,
      reference: titleText,
    ),
  );
}
