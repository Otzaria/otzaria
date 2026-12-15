import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:otzaria/book_common/selection/selected_text_restore.dart';
import 'package:otzaria/book_common/utils/link_anchor_markers.dart';
import 'package:otzaria/book_protection/models/book_protection.dart';
import 'package:otzaria/core/messages/pdf_messages.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/core/windowing/app_window_keys.dart';
import 'package:otzaria/divine_names/models/divine_name_spans.dart';
import 'package:otzaria/divine_names/utils/divine_name_markers.dart';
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
  final String? denialMessage;
  final BookProtection protection;
  final TextDisplayProfile profile;

  const SelectedTextPrintRequest._({
    required this.book,
    required this.html,
    required this.sourceSegments,
    required this.denialMessage,
    required this.protection,
    required this.profile,
  });

  static Future<SelectedTextPrintRequest?> capture({
    required TextBookLoaded state,
    String? selectedText,
    int? lineStart,
    int? lineEnd,
    SourceSelection? source,
    int maxMatchingLineCount = 0,
    BookProtection? verifiedProtection,
  }) async {
    if (selectedText == null || selectedText.trim().isEmpty) return null;
    final profile = state.displayProfile(
      target: TextTarget.body,
      channel: TextChannel.export,
    );
    final text = profile.showAnchorMarkers
        ? selectedText
        : SourceSelection.forCopy(source, selectedText);
    if (text.trim().isEmpty) return null;

    final content = state.content;
    int? first;
    int? last;
    if (lineStart != null && lineEnd != null) {
      final start = lineStart < lineEnd ? lineStart : lineEnd;
      final end = lineStart < lineEnd ? lineEnd : lineStart;
      final loaded = state.loadedLineFlags;
      if (start >= 0 &&
          end < content.length &&
          !(loaded?.skip(start).take(end - start + 1).contains(false) ??
              false)) {
        first = start;
        last = end;
      }
    }

    final book = state.book.copyWith();
    // [verifiedProtection]: מגבלות כל מקורות הבחירה כבר נבדקו, וזו הגנתם המשולבת.
    final protection = verifiedProtection ?? state.protection;
    final limit = verifiedProtection == null
        ? protection.maxPrintSegments
        : null;
    final sourceSegments = first == null ? null : last! - first + 1;
    final denialMessage = switch ((limit, sourceSegments)) {
      (final int max, final int count)
          when count > max || maxMatchingLineCount > max =>
        PdfMessages.printSelectionTooLong,
      (int(), null) => PdfMessages.printSelectionRangeUnavailable,
      _ => null,
    };
    final html = denialMessage == null
        ? await compute(_formatSelectionHtml, (
            text: text,
            hideNoteMarkers:
                !profile.showAnchorMarkers ||
                !state.bodyDisplayProfile.showAnchorMarkers,
            textWithNoteMarkers: profile.showAnchorMarkers
                ? null
                : SourceSelection.withNotesForCopy(source, selectedText),
            lines: first == null
                ? <String>[]
                : content.sublist(first, last! + 1),
            firstLine: first ?? 0,
            names: first == null ? DivineNameSpans.empty : state.divineNames,
            namesAlreadySubstituted:
                state.bodyDisplayProfile.substituteDivineNames,
          ))
        : '';
    return SelectedTextPrintRequest._(
      book: book,
      html: html,
      sourceSegments: sourceSegments,
      denialMessage: denialMessage,
      protection: protection,
      profile: profile,
    );
  }
}

String _formatSelectionHtml(
  ({
    String text,
    bool hideNoteMarkers,
    String? textWithNoteMarkers,
    List<String> lines,
    int firstLine,
    DivineNameSpans names,
    bool namesAlreadySubstituted,
  })
  selection,
) {
  final (
    :text,
    :hideNoteMarkers,
    :textWithNoteMarkers,
    :lines,
    :firstLine,
    :names,
    :namesAlreadySubstituted,
  ) = selection;
  if (lines.isEmpty) {
    return const HtmlEscape(HtmlEscapeMode.element).convert(text);
  }
  if (!names.isEmpty) {
    for (var index = 0; index < lines.length; index++) {
      final marked = injectDivineNameMarkers(
        lines[index],
        names,
        firstLine + index,
      );
      lines[index] = namesAlreadySubstituted
          ? resolveDivineNameMarkers(marked, substituteOtherNames: true)
          : marked;
    }
  }
  final html = resolveHtmlTextForSelection(
    plainText: text,
    selectedIndex: 0,
    sourceContent: lines,
    selectionLineStart: 0,
    selectionLineEnd: lines.length - 1,
    hideNoteMarkers: hideNoteMarkers,
    textWithNoteMarkers: textWithNoteMarkers,
  );
  return html == text
      ? const HtmlEscape(HtmlEscapeMode.element).convert(text)
      : html;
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
      preservePrebuiltLineBreaks: true,
      prebuiltBlocks: [
        PrintBlock(kind: PrintBlockKind.text, text: request.html),
      ],
    ),
  );
}
