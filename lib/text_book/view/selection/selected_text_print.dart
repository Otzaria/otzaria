import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:otzaria/book_common/selection/selected_text_restore.dart';
import 'package:otzaria/book_protection/models/book_protection.dart';
import 'package:otzaria/core/messages/pdf_messages.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/core/windowing/app_window_keys.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/printing/print_content_models.dart';
import 'package:otzaria/printing/view/printing_screen.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/view/reader_print_actions.dart';
import 'package:otzaria/text_book/view/selection/selected_text_copy.dart';
import 'package:otzaria/text_display/text_display_exports.dart';

/// תוכן הבחירה ומדיניות הספר נשמרים יחד לאורך פעולת ההדפסה.
class SelectedTextPrintRequest {
  final TextBook book;
  final String html;
  final int? sourceSegments;
  final int maxMatchingLineCount;
  final BookProtection protection;
  final TextDisplayProfile profile;

  const SelectedTextPrintRequest._({
    required this.book,
    required this.html,
    required this.sourceSegments,
    required this.maxMatchingLineCount,
    required this.protection,
    required this.profile,
  });

  static SelectedTextPrintRequest? capture({
    required TextBookLoaded state,
    required List<String> content,
    required int paragraphIndex,
    String? selectedText,
    int? lineStart,
    int? lineEnd,
    SourceSelection? source,
    int maxMatchingLineCount = 0,
  }) {
    if (selectedText == null || selectedText.trim().isEmpty) return null;
    final profile = state.displayProfile(
      target: TextTarget.body,
      channel: TextChannel.export,
    );
    final text = profile.showAnchorMarkers
        ? selectedText
        : SourceSelection.forCopy(source, selectedText);
    if (text.trim().isEmpty) return null;

    int? first;
    int? last;
    if (lineStart != null && lineEnd != null) {
      final start = lineStart < lineEnd ? lineStart : lineEnd;
      final end = lineStart < lineEnd ? lineEnd : lineStart;
      if (start >= 0 && end < content.length) {
        first = start;
        last = end;
      }
    }
    final html = resolveHtmlTextForSelection(
      plainText: text,
      selectedIndex: paragraphIndex,
      sourceContent: content,
      selectionLineStart: first,
      selectionLineEnd: last,
      divineNames:
          identical(content, state.content) &&
              state.bodyDisplayProfile.substituteDivineNames
          ? state.divineNames
          : null,
    );
    return SelectedTextPrintRequest._(
      book: state.book.copyWith(),
      // בטקסט ללא התאמת HTML, סוגריים משולשים הם תוכן ולא תגיות.
      html: html == text ? const HtmlEscape().convert(text) : html,
      sourceSegments: first == null || last == null ? null : last - first + 1,
      maxMatchingLineCount: maxMatchingLineCount,
      protection: state.protection,
      profile: profile,
    );
  }

  String? get denialMessage {
    final limit = protection.maxPrintSegments;
    if (limit == null) return null;
    if (sourceSegments == null) {
      return PdfMessages.printSelectionRangeUnavailable;
    }
    return sourceSegments! > limit || maxMatchingLineCount > limit
        ? PdfMessages.printSelectionTooLong
        : null;
  }
}

/// משתמש במסך ההדפסה הקיים בלי להרחיב את הקטע לשורות או לכותרות שלמות.
Future<void> showSelectedTextPrintingScreen(
  BuildContext context,
  SelectedTextPrintRequest request,
) async {
  if (!context.mounted) return;
  final denied = request.denialMessage;
  if (denied != null) {
    UiSnack.show(
      context.settingsText(
        denied,
        args: {'max': request.protection.maxPrintSegments ?? 0},
      ),
      window: AppWindowKeys.of(context),
    );
    return;
  }
  await showPrintingScreen(
    context,
    PrintingScreen(
      data: Future.value(''),
      bookId: request.book.title,
      book: request.book,
      protection: request.protection,
      displayProfile: request.profile,
      documentTitle: request.book.title,
      prebuiltBlocks: [
        PrintBlock(kind: PrintBlockKind.text, text: request.html),
      ],
    ),
  );
}
