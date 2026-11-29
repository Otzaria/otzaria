import 'dart:convert';

import 'package:otzaria/models/links.dart';
import 'package:otzaria/text_book/utils/inline_section_markers.dart';
import 'package:otzaria/utils/text/text_manipulation.dart'
    show stripHtmlIfNeeded;

final _heading = RegExp(
  r'^(\s*<h([2-6])\b[^>]*>)([\s\S]*)(</h\2>\s*)$',
  caseSensitive: false,
);
final _nestedHeading = RegExp(r'<h[1-6]\b', caseSensitive: false);
final _existingLink = RegExp(r'<a\b', caseSensitive: false);

/// פסקת הסעיף היא השורה המסומנת, או הראשונה אחרי כותרת עצמאית.
/// לא חוצים כותרת נוספת: היא כבר שייכת לסעיף אחר או לחלוקה פנימית.
int? sectionSourceLine(
  List<String> lines,
  int lineIndex, {
  String? marker,
}) {
  if (lineIndex < 0 || lineIndex >= lines.length) return null;
  if (marker != null && marker.isNotEmpty) return lineIndex;
  if (_heading.firstMatch(lines[lineIndex]) == null) return null;
  for (var line = lineIndex + 1; line < lines.length; line++) {
    final text = lines[line];
    if (_nestedHeading.hasMatch(text)) return null;
    if (stripHtmlIfNeeded(text).trim().isNotEmpty) return line;
  }
  return null;
}

/// מוסיף קישור רק לתווית החלוקה, אחרי הזרקת העוגנים שמודדים את המקור.
String decorateSectionSource({
  required String html,
  required List<String> lines,
  required int lineIndex,
  required Link? Function(int lineIndex) sourceAt,
  String? marker,
}) {
  final sourceLine = sectionSourceLine(lines, lineIndex, marker: marker);
  final source = sourceLine == null ? null : sourceAt(sourceLine);
  final url = source == null
      ? null
      : Uri(
          scheme: 'otzaria',
          host: 'anchor',
          queryParameters: {
            'sourceLine': '$sourceLine',
            'sourceTarget': source.contentIdentityKey,
          },
        ).toString();
  if (marker != null && marker.isNotEmpty) {
    return prependSectionMarker(html, marker, sourceUrl: url);
  }
  if (url == null) return html;
  final heading = _heading.firstMatch(html);
  if (heading == null ||
      _nestedHeading.hasMatch(heading.group(3)!) ||
      _existingLink.hasMatch(heading.group(3)!)) {
    return html;
  }
  return '${heading.group(1)}<a class="section-source" '
      'href="${const HtmlEscape().convert(url)}">${heading.group(3)}</a>'
      '${heading.group(4)}';
}

/// פותר שוב מול קישורי הספר הנוכחי, בלי לנתב קישור ישן ליעד שהוחלף.
Link? sectionSourceLinkFromUrl(
  String url,
  Link? Function(int lineIndex) sourceAt,
) {
  final uri = Uri.tryParse(url);
  if (uri?.scheme != 'otzaria' || uri?.host != 'anchor') return null;
  final line = int.tryParse(uri!.queryParameters['sourceLine'] ?? '');
  if (line == null || line < 0) return null;
  final link = sourceAt(line);
  return link?.contentIdentityKey == uri.queryParameters['sourceTarget']
      ? link
      : null;
}
