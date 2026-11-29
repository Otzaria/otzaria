import 'package:otzaria/models/books.dart';
import 'package:otzaria/text_book/utils/inline_notes_utils.dart'
    show stripInlineNotesFromHeading;

/// סימון על תגית כותרת שמוציא אותה מתוכן העניינים (ומ-heRef): כותרת
/// עיצובית שאינה חלק מתוכן העניינים המוטמע של הספר (ראו epub_to_otzaria).
const String kTocExcludeAttr = 'data-toc="none"';

/// האם שורת `<h#...>` נושאת את סימון ההדרה בתגית הפתיחה.
bool isTocExcludedHeadingLine(String lowerLine) {
  final tagEnd = lowerLine.indexOf('>');
  return tagEnd > 0 && lowerLine.substring(0, tagEnd).contains(kTocExcludeAttr);
}

final RegExp _markdownHeading = RegExp(r'^(#{1,6})\s+(.+?)\s*$');
final RegExp _closedHtmlHeading = RegExp(
  r'^<h([1-6])(?:\s[^>]*)?>.*?</h\1\s*>',
  caseSensitive: false,
  dotAll: true,
);

/// Shared TOC parsing: the single source of truth for how headings are
/// detected and converted to TOC entries.
class TocParser {
  /// Parse TOC entries (hierarchical) from the full book content.
  static List<TocEntry> parseEntriesFromContent(String content) {
    final headers = _extractHeaders(content);
    return _buildHierarchy(headers);
  }

  static List<_Header> _extractHeaders(String content) {
    final List<_Header> headers = [];

    var i = 0;
    for (var start = 0; start <= content.length; i++) {
      var end = content.indexOf('\n', start);
      if (end < 0) end = content.length;
      final lineStart = start;
      start = end + 1;
      // שורה שנפתחת באות אינה כותרת — בלי לחתוך אותה מתוך הספר.
      if (lineStart == end || _startsPlainText(content.codeUnitAt(lineStart))) {
        continue;
      }
      final line = content.substring(lineStart, end).trimLeft();

      // Markdown headings: # .. ######
      // We require a space after the hashes to reduce false positives.
      final md = line.startsWith('#')
          ? _markdownHeading.firstMatch(line)
          : null;
      if (md != null) {
        final level = md.group(1)!.length;
        final text = md.group(2)!.trim();
        if (text.isNotEmpty) {
          headers.add(_Header(text: text, index: i, level: level));
        }
        continue;
      }

      // Match <h1>..</h1> up to <h6>
      // הורדת אותיות רק לשורה שנפתחת ב-<h — שורות הטקסט ארוכות ורובן כאלה.
      if (!line.startsWith('<h') && !line.startsWith('<H')) continue;
      final lower = line.toLowerCase();
      if (lower.length > 3) {
        final c = lower[2];
        final code = c.codeUnitAt(0);
        if (code >= '1'.codeUnitAt(0) && code <= '6'.codeUnitAt(0)) {
          if (isTocExcludedHeadingLine(lower)) continue;
          final level = int.tryParse(c) ?? 1;
          // טקסט שמחוץ לתגית אינו חלק מהכותרת; בלי תג סגירה נשמרת כל השורה.
          final heading = _closedHtmlHeading.firstMatch(line)?.group(0) ?? line;
          final text = _stripHtmlTags(stripInlineNotesFromHeading(heading));
          if (text.isNotEmpty) {
            headers.add(_Header(text: text, index: i, level: level));
          }
          continue;
        }
      }
    }

    return headers;
  }

  static List<TocEntry> _buildHierarchy(List<_Header> headers) {
    final List<TocEntry> roots = [];
    // שרשרת הכותרות הפתוחות: ההורה הוא הקודמת הקרובה שרמתה נמוכה יותר.
    final List<TocEntry> open = [];

    for (final h in headers) {
      while (open.isNotEmpty && open.last.level >= h.level) {
        open.removeLast();
      }
      final parent = open.isEmpty ? null : open.last;
      final entry = TocEntry(
        text: h.text,
        index: h.index,
        level: h.level,
        parent: parent,
      );
      (parent?.children ?? roots).add(entry);
      open.add(entry);
    }

    return roots;
  }

  /// תו שאינו רווח, `#` או `<` — ASCII גלוי או עברית.
  static bool _startsPlainText(int c) =>
      (c > 0x20 && c < 0x7F && c != 0x23 && c != 0x3C) ||
      (c >= 0x0590 && c <= 0x05FF);

  static String _stripHtmlTags(String html) {
    return html.replaceAll(RegExp(r'<[^>]*>'), '').trim();
  }
}

/// Internal representation of a detected heading line.
class _Header {
  final String text;
  final int index;
  final int level;
  _Header({required this.text, required this.index, required this.level});
}
