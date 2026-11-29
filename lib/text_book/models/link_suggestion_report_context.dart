import 'dart:convert';

import 'package:otzaria/models/books.dart';

/// מקור ההצעה נלכד בבניית התפריט, לפני שהכרטיסייה או הבחירה יכולות להשתנות.
class LinkSuggestionReportContext {
  final TextBook book;
  final List<String> lines;
  final int firstLine;
  final int lastLine;
  final String selectedText;

  LinkSuggestionReportContext._({
    required this.book,
    required this.lines,
    required this.firstLine,
    required this.lastLine,
    required this.selectedText,
  });

  static LinkSuggestionReportContext? capture({
    required TextBook book,
    required List<String> content,
    required int paragraphIndex,
    String? selectedText,
    int? lineStart,
    int? lineEnd,
  }) {
    if (!book.isOfficialLibraryBook ||
        (book.filePath?.isNotEmpty ?? false) ||
        paragraphIndex < 0 ||
        paragraphIndex >= content.length) {
      return null;
    }
    var first = paragraphIndex;
    var last = paragraphIndex;
    final selection = selectedText ?? '';
    if (selection.trim().isNotEmpty && lineStart != null && lineEnd != null) {
      first = lineStart < lineEnd ? lineStart : lineEnd;
      last = lineStart < lineEnd ? lineEnd : lineStart;
      if (first < 0 || last >= content.length) return null;
    }
    return LinkSuggestionReportContext._(
      book: book.copyWith(),
      lines: List<String>.unmodifiable(content.sublist(first, last + 1)),
      firstLine: first,
      lastLine: last,
      selectedText: selection,
    );
  }

  String get sourceIdentity => jsonEncode({
    'kind': 'linkSuggestion',
    'bookId': book.id,
    'bookTitle': book.title,
    'source': book.source.wireKey,
    'externalLibraryId': book.externalLibraryId,
    'categoryId': book.categoryId,
    'versionTitle': book.versionTitle,
    'lineStart': firstLine + 1,
    'lineEnd': lastLine + 1,
  });
}
